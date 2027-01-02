//
//  WebPublisher.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation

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

    public init(environment: UsageEnvironment) {
        self.environment = environment
    }

    public static func isValidKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    public func saveKey(_ key: String, for origin: DashboardOrigin) throws {
        guard Self.isValidKey(key) else { throw WebUploadIssue.unauthorized }
        try environment.credentials.setGenericPassword(
            Data(key.utf8), service: Self.keychainService, account: origin.url.absoluteString)
    }

    /// Reuse a 30-day read from the companion if available.
    ///
    /// A failed read omits history; no read for that range requires a separate one.
    public func upload(
        to origin: DashboardOrigin, services: [ServiceUsage], preferences: QuotaDisplayPreferences,
        month: Result<UsageHistory, UsageHistoryIssue>? = nil, calendar: Calendar = .current
    ) async -> Result<Date, WebUploadIssue> {
        guard !Task.isCancelled else { return .failure(.network) }
        guard
            let data = try? environment.credentials.genericPassword(
                service: Self.keychainService, account: origin.url.absoluteString),
            let key = String(data: data, encoding: .utf8), Self.isValidKey(key)
        else { return .failure(.keychain) }
        let now = environment.now()
        let history: UsageHistory?
        switch month {
        case .failure:
            history = nil
        case .success(let current)
        where current.range == .thirtyDays && calendar.isDate(current.interval.end, inSameDayAs: now):
            history = current
        default:
            history = try? UsageHistoryReader(environment: environment).read(.thirtyDays, now: now, calendar: calendar)
                .get()
        }
        let snapshot = WebSnapshot(
            capturedAt: now, services: services, preferences: preferences, month: history, calendar: calendar)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var request = URLRequest(url: origin.url.appending(path: "v1/snapshot"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            try Task.checkCancellation()
            request.httpBody = try encoder.encode(snapshot)
            let (_, response) = try await environment.transport.data(for: request, followRedirects: false)
            switch response.statusCode {
            case 204: return .success(environment.now())
            case 401, 403: return .failure(.unauthorized)
            case 300..<500: return .failure(.rejected)
            default: return .failure(.network)
            }
        } catch {
            return .failure(.network)
        }
    }
}
