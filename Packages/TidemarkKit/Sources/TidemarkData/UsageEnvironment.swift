//
//  UsageEnvironment.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/11/3.
//

import Foundation
import Security

/// Generic-password items. Tidemark writes only its own; Codex's and Claude Code's are read-only.
public protocol CredentialStore: Sendable {
    /// Returns the item's data, or nil when it does not exist. Throws when access is denied or cancelled.
    func genericPassword(service: String, account: String?) throws -> Data?
    /// Adds or replaces the item.
    func setGenericPassword(_ data: Data, service: String, account: String) throws
}

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest, followRedirects: Bool) async throws -> (Data, HTTPURLResponse)
}

/// Where Tidemark looks, and how it reaches credentials and the network.
public struct UsageEnvironment: Sendable {
    public var home: URL
    public var codexHome: URL
    public var ccSwitchHome: URL
    /// Tidemark's own directory; the last-good store and the statusline tap live here.
    public var supportDirectory: URL
    public var credentials: any CredentialStore
    public var transport: any HTTPTransport
    /// Asks Claude Code to refresh its usage cache; Claude's credentials are never read.
    public var claudeUsage: any ClaudeUsageCommand
    /// Asks the Antigravity CLI (`agy`) for Gemini plan quota; credentials are never read.
    public var agyUsage: any AgyUsageCommand
    public var now: @Sendable () -> Date

    public init(
        home: URL, codexHome: URL, ccSwitchHome: URL, supportDirectory: URL, credentials: any CredentialStore,
        transport: any HTTPTransport, claudeUsage: any ClaudeUsageCommand, agyUsage: any AgyUsageCommand,
        now: @escaping @Sendable () -> Date
    ) {
        self.home = home
        self.codexHome = codexHome
        self.ccSwitchHome = ccSwitchHome
        self.supportDirectory = supportDirectory
        self.credentials = credentials
        self.transport = transport
        self.claudeUsage = claudeUsage
        self.agyUsage = agyUsage
        self.now = now
    }

    /// The real paths (honoring `$CODEX_HOME`), the login Keychain, an uncached URL session, and
    /// the installed `claude` and `agy`.
    public static var current: UsageEnvironment { current(proxyOverride: ProxyOverride()) }

    /// Like `current`, routing through the settings proxy in `proxyOverride` when it has one.
    public static func current(proxyOverride: ProxyOverride) -> UsageEnvironment {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"].nonEmpty.map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        // One proxy, so the login shell is read once for every request.
        let proxy = UsageProxy.live(home: home, override: proxyOverride)
        return UsageEnvironment(
            home: home, codexHome: codexHome ?? home.appending(path: ".codex"),
            ccSwitchHome: home.appending(path: ".cc-switch"),
            supportDirectory: home.appending(path: "Library/Application Support/Tidemark"),
            credentials: KeychainCredentialStore(),
            transport: URLSessionTransport(proxy: proxy), claudeUsage: ClaudeCLIUsageCommand(home: home, proxy: proxy),
            agyUsage: AgyCLIUsageCommand(home: home, proxy: proxy), now: { Date() })
    }
}

/// Every file Tidemark reads or writes. Only files under `supportDirectory` are ever written.
extension UsageEnvironment {
    /// Claude Code's state: the signed-in account and its usage cache.
    var claudeStateFile: URL { home.appending(path: ".claude.json") }
    var ccSwitchClaudeStore: URL { ccSwitchHome.appending(path: "claude_accounts.json") }
    var ccSwitchClaudeAccounts: URL { ccSwitchHome.appending(path: "claude-accounts") }
    var codexSessionsDirectory: URL { codexHome.appending(path: "sessions") }
    var codexAuthFile: URL { codexHome.appending(path: "auth.json") }
    var codexConfigFile: URL { codexHome.appending(path: "config.toml") }
    /// CC Switch's managed Codex OAuth accounts. CC Switch overwrites it from memory, so a write here is lost
    /// and a renewal signs the account out.
    var ccSwitchOAuthStore: URL { ccSwitchHome.appending(path: "codex_oauth_auth.json") }
    /// The account CC Switch last made live for Codex, without secrets.
    var ccSwitchLiveCodexMarker: URL { ccSwitchHome.appending(path: "codex_managed_oauth_live_auth.json") }
    var ccSwitchDatabase: URL { ccSwitchHome.appending(path: "cc-switch.db") }
    /// The optional statusline tap.
    var claudeStatuslineFile: URL { supportDirectory.appending(path: "claude-rate-limits.json") }
    var snapshotFile: URL { supportDirectory.appending(path: "usage-snapshots.json") }
    var codexTokenLockFile: URL { supportDirectory.appending(path: "codex-tokens.lock") }
}

struct CredentialAccessError: Error {
    let status: OSStatus
}

struct KeychainCredentialStore: CredentialStore {
    func genericPassword(service: String, account: String?) throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true
        ]
        if let account { query[kSecAttrAccount as String] = account }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw CredentialAccessError(status: status)
        }
    }

    func setGenericPassword(_ data: Data, service: String, account: String) throws {
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        var status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            let label = service == WebPublisher.keychainService ? "Tidemark Web Dashboard" : "Tidemark Codex Sign-ins"
            let new = item.merging([kSecValueData as String: data, kSecAttrLabel as String: label]) { $1 }
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialAccessError(status: status) }
    }
}

final class URLSessionTransport: HTTPTransport {
    private let proxy: UsageProxy

    init(proxy: UsageProxy) {
        self.proxy = proxy
    }

    func data(for request: URLRequest, followRedirects: Bool) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        // No disk or memory cache and no cookies: answers are read once and dropped.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        try UsageProxy.configure(configuration, route: await proxy.route(for: url))
        try Task.checkCancellation()
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: followRedirects ? nil : NoRedirects())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    // A 307 or 308 could otherwise forward the snapshot body to a different host. (docs-ai 014)
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
