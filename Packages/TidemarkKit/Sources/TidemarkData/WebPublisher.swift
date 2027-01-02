//
//  WebPublisher.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation
import zlib

/// Each HTTPS origin gets its own Keychain account.
public struct DashboardOrigin: Equatable, Sendable {
    public let url: URL

    public init?(_ address: String) {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text, encodingInvalidCharacters: false),
            parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
            parts.user == nil, parts.password == nil, parts.percentEncodedHost?.contains("%") == false,
            (1...65535).contains(parts.port ?? 443), parts.path.isEmpty || parts.path == "/",
            parts.query == nil, parts.fragment == nil
        else { return nil }
        parts.scheme = "https"
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        parts.path = ""
        guard let url = parts.url else { return nil }
        self.url = url
    }
}

public enum WebUploadIssue: Error, Equatable, Sendable {
    case keychain, unauthorized, rejected, network
}

/// Independent of the providers' live refresh. Keychain access, history reads and encoding run
/// outside the main actor, even when the settings window initiates the upload.
public actor WebPublisher {
    public static let intervalSeconds = 300
    static let keychainService = "com.samuelhe.Tidemark.dashboard-upload"
    private let environment: UsageEnvironment
    private let historyReader: UsageHistoryReader
    private struct Acknowledgement {
        let snapshot: WebSnapshot
        let etag: String
    }
    private var acknowledged: [URL: Acknowledgement] = [:]

    public init(environment: UsageEnvironment, historyReader: UsageHistoryReader) {
        self.environment = environment
        self.historyReader = historyReader
    }

    public static func isValidKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    public func saveKey(_ key: String, for origin: DashboardOrigin) throws {
        guard Self.isValidKey(key) else { throw WebUploadIssue.unauthorized }
        try environment.credentials.setGenericPassword(
            Data(key.utf8), service: Self.keychainService, account: origin.url.absoluteString)
    }

    /// Sends visible plans and history changes since the last acknowledged upload.
    ///
    /// A failed read omits all history, clearing it on the server until the next successful read.
    public func upload(
        to origin: DashboardOrigin, services: [ServiceUsage], preferences: QuotaDisplayPreferences,
        calendar: Calendar = .current
    ) async -> Result<Date, WebUploadIssue> {
        guard !Task.isCancelled else { return .failure(.network) }
        guard
            let data = try? environment.credentials.genericPassword(
                service: Self.keychainService, account: origin.url.absoluteString),
            let key = String(data: data, encoding: .utf8), Self.isValidKey(key)
        else { return .failure(.keychain) }
        let now = environment.now()
        let history = try? await historyReader.readAll(now: now, calendar: calendar).get()
        let snapshot = WebSnapshot(
            capturedAt: now, services: services, preferences: preferences, history: history, calendar: calendar)
        do {
            let base = acknowledged[origin.url]
            var response = try await send(snapshot, to: origin, key: key, base: base)
            // The server may have lost its file, or committed a request whose response we missed.
            // Only a failed precondition warrants resending the same capture in full. (docs-ai 014.003)
            if response.statusCode == 412, base != nil {
                acknowledged[origin.url] = nil
                response = try await send(snapshot, to: origin, key: key, base: nil)
            }
            switch response.statusCode {
            case 204:
                acknowledged[origin.url] = response.value(forHTTPHeaderField: "ETag").map {
                    Acknowledgement(snapshot: snapshot, etag: $0)
                }
                return .success(environment.now())
            case 401, 403: return .failure(.unauthorized)
            case 300..<500: return .failure(.rejected)
            default: return .failure(.network)
            }
        } catch {
            return .failure(.network)
        }
    }

    private func send(
        _ snapshot: WebSnapshot, to origin: DashboardOrigin, key: String, base: Acknowledgement?
    ) async throws -> HTTPURLResponse {
        try Task.checkCancellation()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var request = URLRequest(url: origin.url.appending(path: "v1/snapshot"))
        request.httpMethod = base == nil ? "PUT" : "PATCH"
        request.setValue(base?.etag, forHTTPHeaderField: "If-Match")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let payload = base.map { snapshot.delta(from: $0.snapshot) } ?? snapshot
        request.httpBody = try gzip(encoder.encode(payload))
        let (_, response) = try await environment.transport.data(for: request, followRedirects: false)
        return response
    }

    private func gzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        // MAX_WBITS + 16 asks zlib for a gzip header and trailer, not raw DEFLATE.
        guard
            deflateInit2_(
                &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY,
                ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw WebUploadIssue.network }
        defer { deflateEnd(&stream) }

        var compressed = Data(count: Int(deflateBound(&stream, uLong(data.count))))
        let status = data.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            compressed.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(source.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(destination.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw WebUploadIssue.network }
        compressed.count = Int(stream.total_out)
        return compressed
    }
}
