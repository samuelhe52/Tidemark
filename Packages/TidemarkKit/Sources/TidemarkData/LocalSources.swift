//
//  LocalSources.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2026/11/3.
//

import Foundation

/// Reads the files other tools write. Every file is opened read-only, and only quota and
/// identity fields are kept. Managed ID tokens are decoded only for user identity hints.
struct LocalSources {
    let environment: UsageEnvironment

    struct ClaudeAccount {
        var accountUUID: String?
        var email: String?
        /// `oauthAccount.organizationType` without its `claude_` prefix, such as `pro` or `max`.
        var plan: String?
        /// Nil means Claude Code's default login, not a managed directory.
        var configDirectory: URL?

        var id: String { AccountKey.claude(accountUUID) }
    }

    /// The default login first when known, then CC Switch's other managed logins by email.
    ///
    /// CC Switch moves the selected login to the default slot but leaves its managed profile
    /// behind, so that profile is skipped. Logins sharing a user UUID count as one account.
    /// (docs-ai 013)
    func claudeAccounts(defaultLogin: ClaudeAccount) -> [ClaudeAccount] {
        struct Store: Decodable {
            struct Entry: Decodable {
                let localId: String
                let email: String?
            }
            /// Keyed `accountUuid:organizationUuid`.
            let accounts: [String: Entry]
        }
        guard let data = try? Self.bounded(environment.ccSwitchClaudeStore, maximumBytes: 4 * 1024 * 1024),
            let store = try? JSONDecoder().decode(Store.self, from: data)
        else { return [defaultLogin] }

        var seen: Set<String> = [defaultLogin.id]
        var others: [ClaudeAccount] = []
        for (key, entry) in store.accounts.sorted(by: { $0.key < $1.key }) {
            let uuid = key.prefix { $0 != ":" }
            // The ID becomes a path component.
            guard !uuid.isEmpty, !entry.localId.isEmpty, entry.localId.allSatisfy(\.isHexDigit) else { continue }
            let account = ClaudeAccount(
                accountUUID: String(uuid), email: entry.email.nonEmpty,
                configDirectory: environment.ccSwitchClaudeAccounts.appending(path: "\(entry.localId)/config"))
            if seen.insert(account.id).inserted { others.append(account) }
        }
        others.sort { ($0.email ?? "", $0.id) < ($1.email ?? "", $1.id) }
        return defaultLogin.accountUUID != nil || others.isEmpty ? [defaultLogin] + others : others
    }

    struct ClaudeFile {
        var account = ClaudeAccount()
        var cache: QuotaParser.ClaudeCache?
        var issue: QuotaReadIssue?
    }

    /// Read the same profile the CLI will use. Keep the original path for Claude Code's Keychain lookup.
    func claudeFile(in directory: URL? = nil) -> ClaudeFile {
        let url = directory?.appending(path: ".claude.json") ?? environment.claudeStateFile
        guard FileManager.default.fileExists(atPath: url.path) else { return ClaudeFile(issue: .missing) }
        guard let data = try? Self.bounded(url, maximumBytes: 8 * 1024 * 1024) else {
            return ClaudeFile(issue: .unreadable)
        }
        var file = ClaudeFile()
        if let account = QuotaParser.object(data)?["oauthAccount"] as? [String: Any] {
            let organization = account["organizationType"] as? String
            file.account = ClaudeAccount(
                accountUUID: account["accountUuid"] as? String, email: account["emailAddress"] as? String,
                plan: organization.flatMap { $0.hasPrefix("claude_") ? String($0.dropFirst(7)) : nil }.nonEmpty,
                configDirectory: directory)
        }
        file.cache = QuotaParser.claudeCache(data)
        if file.cache == nil { file.issue = .unrecognized }
        return file
    }

    /// The optional statusline tap, which reports what the running Claude Code last learned.
    func claudeStatusline() -> [QuotaWindow] {
        guard let data = try? Self.bounded(environment.claudeStatuslineFile, maximumBytes: 1024 * 1024) else {
            return []
        }
        return QuotaParser.claudeStatusline(data)
    }

    /// Newest `token_count.rate_limits` in the newest rollout, from a bounded tail only.
    func codexRollout() -> (windows: [QuotaWindow], issue: QuotaReadIssue?) {
        let manager = FileManager.default
        let sessions = environment.codexSessionsDirectory
        guard manager.fileExists(atPath: sessions.path) else { return ([], .missing) }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard
            let enumerator = manager.enumerator(
                at: sessions, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        else { return ([], .unreadable) }
        var newest: (url: URL, date: Date)?
        for case let url as URL in enumerator {
            guard url.lastPathComponent.hasPrefix("rollout-"), url.pathExtension == "jsonl",
                let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true, let date = values.contentModificationDate
            else { continue }
            if newest.map({ date > $0.date }) ?? true { newest = (url, date) }
        }
        guard let url = newest?.url else { return ([], .missing) }
        do {
            // One bounded tail, 400 lines at most. Never scan conversation bodies from the start.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let size = try handle.seekToEnd()
            let window: UInt64 = 512 * 1024
            let offset = size > window ? size - window : 0
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: Int(window)) ?? Data()
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
            if offset > 0, !lines.isEmpty { lines.removeFirst() }
            let marker = Data("\"rate_limits\"".utf8)
            for line in lines.suffix(400).reversed() where line.range(of: marker) != nil {
                let windows = QuotaParser.codexEvent(Data(line))
                if !windows.isEmpty { return (windows, nil) }
            }
            return ([], .unrecognized)
        } catch {
            return ([], .unreadable)
        }
    }

    /// When `auth.json` last changed: CC Switch rewrites it when it switches accounts, so a rollout
    /// event older than this may belong to the previous account. Metadata only.
    func codexAuthModified() -> Date? {
        try? environment.codexAuthFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    struct CodexAuthIdentity: Equatable {
        /// The ChatGPT workspace `auth.json` is signed in with.
        var accountID: String?
        /// The signed-in user, from the ID token's claims.
        var userIdentity: String?
    }

    /// Who `auth.json` is signed in as. Only `tokens.account_id` and `tokens.id_token` are decoded,
    /// and the ID token only for its identity claims.
    func codexAuthIdentity() -> CodexAuthIdentity {
        struct Auth: Decodable {
            struct Tokens: Decodable {
                let account_id: String?
                let id_token: String?
            }
            let tokens: Tokens?
        }
        guard let data = try? Self.bounded(environment.codexAuthFile, maximumBytes: 1024 * 1024),
            let tokens = (try? JSONDecoder().decode(Auth.self, from: data))?.tokens
        else { return CodexAuthIdentity() }
        return CodexAuthIdentity(
            accountID: tokens.account_id.nonEmpty, userIdentity: tokens.id_token.flatMap(QuotaParser.tokenIdentity))
    }

    /// Codex's configured `cli_auth_credentials_store`.
    func codexCredentialStore() -> CodexCredentialStore {
        guard let data = try? Self.bounded(environment.codexConfigFile, maximumBytes: 1024 * 1024),
            let text = String(data: data, encoding: .utf8)
        else { return .file }
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { break }  // Only top-level keys apply.
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            guard parts.count == 2,
                parts[0].trimmingCharacters(in: .whitespaces) == "cli_auth_credentials_store"
            else { continue }
            let value = parts[1].split(separator: "#").first ?? ""
            return CodexCredentialStore(value.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")))
        }
        return .file
    }

    struct ManagedCodexAccount: Equatable, Sendable {
        let localID: String
        let chatGPTAccountID: String
        let email: String?
        let userIdentity: String?
        /// CC Switch 4.0.60 saves no access token; a proposed version (PR 10410) does.
        let accessToken: String?
    }

    /// CC Switch's managed Codex account identities.
    func managedCodexAccounts() -> [ManagedCodexAccount] {
        struct Store: Decodable {
            struct Account: Decodable {
                let chatgptAccountId: String?
                let email: String?
                let idToken: String?
                let accessToken: String?
            }
            let accounts: [String: Account]?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = try? Self.bounded(environment.ccSwitchOAuthStore, maximumBytes: 4 * 1024 * 1024),
            let store = try? decoder.decode(Store.self, from: data)
        else { return [] }
        return (store.accounts ?? [:]).compactMap { localID, account in
            guard !localID.isEmpty, let id = account.chatgptAccountId, !id.isEmpty else { return nil }
            return ManagedCodexAccount(
                localID: localID, chatGPTAccountID: id, email: account.email,
                userIdentity: account.idToken.flatMap(QuotaParser.tokenIdentity),
                accessToken: account.accessToken.nonEmpty)
        }.sorted { $0.localID < $1.localID }
    }

    /// The account CC Switch last made live for Codex, from its identity marker (no secrets).
    func managedLiveCodexAccountID() -> String? {
        struct Marker: Decodable { let chatgpt_account_id: String? }
        guard let data = try? Self.bounded(environment.ccSwitchLiveCodexMarker, maximumBytes: 64 * 1024) else {
            return nil
        }
        return (try? JSONDecoder().decode(Marker.self, from: data))?.chatgpt_account_id
    }

    static func bounded(_ url: URL, maximumBytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        return data
    }
}

/// Where Codex keeps its sign-in, from `cli_auth_credentials_store` in `config.toml`.
enum CodexCredentialStore: Equatable {
    /// `auth.json`, the default.
    case file
    /// The login Keychain only.
    case keyring
    /// The Keychain, falling back to `auth.json`.
    case auto
    /// A value Tidemark does not know: no Keychain read, and `auth.json` only as a fallback.
    case other(String)

    init(_ value: String) {
        switch value {
        case "file": self = .file
        case "keyring": self = .keyring
        case "auto": self = .auto
        default: self = .other(value)
        }
    }

    var usesKeychain: Bool { self == .keyring || self == .auto }
    var mayUseFile: Bool { self != .keyring }
}
