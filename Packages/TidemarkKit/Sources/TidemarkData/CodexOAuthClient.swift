//
//  CodexOAuthClient.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/12/23.
//

import Foundation

struct CodexCredentialError: Error, Equatable {
    let issue: QuotaReadIssue
    var retryAfter: TimeInterval? = nil
}

/// OpenAI's OAuth endpoints as Codex uses them: device-code sign-in and refresh-token renewal.
///
/// Only Tidemark's own sign-ins go through here. A refresh token works once, so renewing one that
/// Codex or CC Switch also holds would sign them out.
struct CodexOAuthClient: Sendable {
    struct Tokens: Sendable {
        let access: String
        let refresh: String?
        let idToken: String?
        let expiry: Date
    }

    private struct Answer {
        let status: Int
        let body: [String: Any]
        let retryAfter: String?
    }

    private static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    private static let issuer = "https://auth.openai.com"

    let environment: UsageEnvironment

    // MARK: - Renewal

    /// Spends `refresh`. The caller must save the returned refresh token before anything else.
    func renew(_ refresh: String) async throws -> Tokens {
        let answer: Answer
        do {
            answer = try await postForm([
                ("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", Self.clientID),
                ("scope", "openid profile email")
            ])
        } catch { throw CodexCredentialError(issue: error is UsageProxyError ? .proxyUnavailable : .requestFailed) }
        switch answer.status {
        case 200..<300:
            guard let tokens = tokens(answer.body) else { throw CodexCredentialError(issue: .requestFailed) }
            return tokens
        case 429:
            throw CodexCredentialError(
                issue: .rateLimited,
                retryAfter: LiveRequestGate.retryAfter(answer.retryAfter, now: environment.now()))
        case 400, 401:
            throw CodexCredentialError(issue: .credentialExpired)
        default:
            throw CodexCredentialError(issue: .requestFailed)
        }
    }

    // MARK: - Device-code sign-in

    func requestCode() async throws -> CodexSignInCode {
        let answer = try await signInAnswer {
            try await postJSON("/api/accounts/deviceauth/usercode", ["client_id": Self.clientID])
        }
        guard (200..<300).contains(answer.status),
            let deviceID = (answer.body["device_auth_id"] as? String).nonEmpty,
            let userCode = ((answer.body["user_code"] ?? answer.body["usercode"]) as? String).nonEmpty
        else { throw CodexSignInError.unavailable }
        // OpenAI sends the interval as a string.
        let interval =
            QuotaParser.number(answer.body["interval"]) ?? (answer.body["interval"] as? String).flatMap(Double.init)
        let lifetime = QuotaParser.number(answer.body["expires_in"]).flatMap { $0 > 0 && $0 < 86400 ? $0 : nil } ?? 900
        return CodexSignInCode(
            userCode: userCode, verificationURL: URL(string: "\(Self.issuer)/codex/device")!,
            expiresAt: environment.now().addingTimeInterval(lifetime), deviceID: deviceID,
            interval: min(max(interval ?? 5, 1), 60))
    }

    /// Nil while the user has not approved the code yet.
    func poll(_ code: CodexSignInCode) async throws -> Tokens? {
        guard environment.now() < code.expiresAt else { throw CodexSignInError.expired }
        let answer = try await signInAnswer {
            try await postJSON(
                "/api/accounts/deviceauth/token", ["device_auth_id": code.deviceID, "user_code": code.userCode])
        }
        switch answer.status {
        case 200..<300: break
        case 403, 404: return nil
        case 410: throw CodexSignInError.expired
        default: throw CodexSignInError.unavailable
        }
        guard let grant = (answer.body["authorization_code"] as? String).nonEmpty,
            let verifier = (answer.body["code_verifier"] as? String).nonEmpty
        else { throw CodexSignInError.unavailable }
        let exchange = try await signInAnswer {
            try await postForm([
                ("grant_type", "authorization_code"), ("code", grant),
                ("redirect_uri", "\(Self.issuer)/deviceauth/callback"), ("client_id", Self.clientID),
                ("code_verifier", verifier)
            ])
        }
        guard (200..<300).contains(exchange.status), let tokens = tokens(exchange.body) else {
            throw CodexSignInError.unavailable
        }
        return tokens
    }

    // MARK: - Requests

    private func tokens(_ body: [String: Any]) -> Tokens? {
        guard let access = (body["access_token"] as? String).nonEmpty else { return nil }
        let seconds = QuotaParser.number(body["expires_in"]).flatMap { $0 > 0 && $0 < 1e9 ? $0 : nil } ?? 3600
        return Tokens(
            access: access, refresh: (body["refresh_token"] as? String).nonEmpty,
            idToken: (body["id_token"] as? String).nonEmpty,
            expiry: QuotaParser.tokenExpiry(access) ?? environment.now().addingTimeInterval(seconds))
    }

    private func signInAnswer(_ send: () async throws -> Answer) async throws -> Answer {
        do { return try await send() } catch {
            try Task.checkCancellation()
            throw error is UsageProxyError ? CodexSignInError.proxyUnavailable : CodexSignInError.network
        }
    }

    private func postForm(_ fields: [(String, String)]) async throws -> Answer {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let body = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
        return try await post("/oauth/token", type: "application/x-www-form-urlencoded", body: Data(body.utf8))
    }

    private func postJSON(_ path: String, _ fields: [String: String]) async throws -> Answer {
        try await post(path, type: "application/json", body: JSONEncoder().encode(fields))
    }

    private func post(_ path: String, type: String, body: Data) async throws -> Answer {
        var request = URLRequest(url: URL(string: Self.issuer + path)!)
        request.httpMethod = "POST"
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        request.timeoutInterval = 15
        let (data, response) = try await environment.transport.data(for: request, followRedirects: true)
        return Answer(
            status: response.statusCode, body: QuotaParser.object(data) ?? [:],
            retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
    }
}

/// A one-time code the user approves on OpenAI's page.
public struct CodexSignInCode: Equatable, Sendable {
    public let userCode: String
    public let verificationURL: URL
    public let expiresAt: Date
    let deviceID: String
    let interval: TimeInterval
}

public enum CodexSignInError: Error, Equatable, Sendable {
    /// OpenAI refused, or answered without what a sign-in needs.
    case unavailable
    /// The code was not approved in time.
    case expired
    case network
    case proxyUnavailable
    /// The Keychain item could not be read or written.
    case saveFailed
}

/// An account signed in to Tidemark itself.
public struct CodexSignedInAccount: Identifiable, Equatable, Sendable {
    public let id: String
    public let email: String?
    /// OpenAI rejected its renewal; only a new sign-in helps.
    public let isExpired: Bool
}
