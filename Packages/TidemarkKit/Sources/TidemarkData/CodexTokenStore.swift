//
//  CodexTokenStore.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/12/23.
//

import Darwin
import Foundation

/// A Codex quota belongs to one user in one workspace. Emails are not unique across workspaces.
struct CodexIdentity: Hashable, Codable, Sendable {
    let user: String
    let workspace: String
}

/// Tidemark's own Codex tokens, in one Keychain item.
///
/// - Sign-ins made in Tidemark, which only Tidemark renews.
/// - Copies of the access token Codex used while an account was active. Their refresh tokens stay
///   with Codex and CC Switch and are never stored here.
///
/// A file lock serializes changes between Tidemark processes, so none spends a refresh token twice.
actor CodexTokenStore {
    struct SignIn: Codable, Equatable, Sendable {
        let id: String
        let identity: CodexIdentity
        var email: String?
        var refresh: String
        var access: String
        var expiry: Date
    }

    struct Copy: Codable, Equatable, Sendable {
        let identity: CodexIdentity
        let access: String
        let expiry: Date
    }

    struct Contents: Codable, Equatable, Sendable {
        var version = 1
        var signIns: [SignIn] = []
        var copies: [Copy] = []
    }

    private struct Rotation {
        let spent: String
        let renewed: SignIn
    }

    static let service = "com.samuelhe.Tidemark.codex-tokens"
    private static let keychainAccount = "codex"
    /// Tokens this close to expiry are not used.
    private static let expiryMargin: TimeInterval = 60

    private let environment: UsageEnvironment
    private let client: CodexOAuthClient
    private let lockWait: TimeInterval
    /// Renewals not saved yet: the write is retried, never the exchange, whose refresh token is spent.
    private var unsaved: [String: Rotation] = [:]
    /// Refresh tokens OpenAI rejected. Sending one again cannot help.
    private var rejectedRefreshes: Set<String> = []
    /// A Keychain refusal is remembered until the user asks again, so a denied prompt never repeats.
    private var refused = false

    init(environment: UsageEnvironment, lockWait: TimeInterval = 20) {
        self.environment = environment
        client = CodexOAuthClient(environment: environment)
        self.lockWait = lockWait
    }

    func allowKeychainPrompt() { refused = false }

    /// Empty when the item is missing or unreadable.
    func contents() -> Contents { (try? load()) ?? Contents() }

    func signedInAccounts() -> [CodexSignedInAccount] {
        contents().signIns.map {
            CodexSignedInAccount(id: $0.id, email: $0.email, isExpired: rejectedRefreshes.contains($0.refresh))
        }.sorted { ($0.email ?? $0.id) < ($1.email ?? $1.id) }
    }

    // MARK: - Copies

    /// Keeps the access token of the account Codex is using, and drops expired copies.
    func copy(_ access: String, expiry: Date, for identity: CodexIdentity) async throws {
        let copy = Copy(identity: identity, access: access, expiry: expiry)
        guard expiry > environment.now(), try !load().copies.contains(copy) else { return }
        try await withLock {
            var contents = try load()
            let now = environment.now()
            contents.copies.removeAll { $0.identity == identity || $0.expiry <= now }
            contents.copies.append(copy)
            try save(contents)
        }
    }

    // MARK: - Sign-ins

    /// Adds a completed sign-in, or replaces the one for the same user and workspace under its old ID.
    func add(_ tokens: CodexOAuthClient.Tokens) async throws {
        guard let refresh = tokens.refresh,
            let user = [tokens.idToken, tokens.access].lazy.compactMap({ $0.flatMap(QuotaParser.tokenIdentity) }).first,
            let workspace = [tokens.idToken, tokens.access].lazy
                .compactMap({ $0.flatMap(QuotaParser.tokenWorkspace) }).first
        else { throw CodexSignInError.unavailable }
        let identity = CodexIdentity(user: user, workspace: workspace)
        refused = false
        do {
            try await withLock {
                var contents = try load()
                let old = contents.signIns.first { $0.identity == identity }
                let id = old?.id ?? UUID().uuidString.lowercased()
                contents.signIns.removeAll { $0.identity == identity }
                contents.signIns.append(
                    SignIn(
                        id: id, identity: identity, email: tokens.idToken.flatMap(QuotaParser.tokenEmail) ?? old?.email,
                        refresh: refresh, access: tokens.access, expiry: tokens.expiry))
                try save(contents)
                unsaved[id] = nil
            }
        } catch { throw CodexSignInError.saveFailed }
    }

    func remove(_ id: String) async throws {
        refused = false
        do {
            try await withLock {
                var contents = try load()
                contents.signIns.removeAll { $0.id == id }
                try save(contents)
                unsaved[id] = nil
            }
        } catch { throw CodexSignInError.saveFailed }
    }

    /// A usable access token for a sign-in, renewing it when it is near expiry or in `rejected`.
    func accessToken(signIn id: String, rejected: Set<String>) async throws -> String {
        func usable(_ signIn: SignIn) -> Bool {
            signIn.expiry > environment.now().addingTimeInterval(Self.expiryMargin) && !rejected.contains(signIn.access)
        }
        let first = try signIn(id, in: load())
        if unsaved[id] == nil {
            if usable(first) { return first.access }
            if rejectedRefreshes.contains(first.refresh) { throw CodexCredentialError(issue: .credentialExpired) }
        }
        return try await withLock {
            if let rotation = unsaved[id] {
                try commit(rotation)
                if usable(rotation.renewed) { return rotation.renewed.access }
            }
            // Another Tidemark process may have renewed it while this one waited for the lock.
            var current = try signIn(id, in: load())
            if usable(current) { return current.access }
            let spent = current.refresh
            guard !rejectedRefreshes.contains(spent) else { throw CodexCredentialError(issue: .credentialExpired) }
            let tokens: CodexOAuthClient.Tokens
            do { tokens = try await client.renew(spent) } catch let error as CodexCredentialError {
                if error.issue == .credentialExpired { rejectedRefreshes.insert(spent) }
                throw error
            }
            current.refresh = tokens.refresh ?? spent
            current.access = tokens.access
            current.expiry = tokens.expiry
            let rotation = Rotation(spent: spent, renewed: current)
            unsaved[id] = rotation
            try commit(rotation)
            guard usable(current) else { throw CodexCredentialError(issue: .credentialExpired) }
            return current.access
        }
    }

    /// Saves a renewal unless the account was signed out or signed in again meanwhile.
    private func commit(_ rotation: Rotation) throws {
        let id = rotation.renewed.id
        var contents = try load()
        guard let index = contents.signIns.firstIndex(where: { $0.id == id }) else {
            unsaved[id] = nil
            throw CodexCredentialError(issue: .noCredential)
        }
        if contents.signIns[index].refresh == rotation.spent {
            contents.signIns[index] = rotation.renewed
            try save(contents)
        }
        unsaved[id] = nil
    }

    private func signIn(_ id: String, in contents: Contents) throws -> SignIn {
        guard let signIn = contents.signIns.first(where: { $0.id == id }) else {
            throw CodexCredentialError(issue: .noCredential)
        }
        return signIn
    }

    // MARK: - Keychain

    /// Throws rather than returning an empty store when the item exists but can't be read, so that
    /// a later save never replaces sign-ins it could not see.
    private func load() throws -> Contents {
        guard !refused else { throw CodexCredentialError(issue: .accessDenied) }
        let data: Data?
        do {
            data = try environment.credentials.genericPassword(service: Self.service, account: Self.keychainAccount)
        } catch {
            refused = true
            throw CodexCredentialError(issue: .accessDenied)
        }
        guard let data else { return Contents() }
        guard let contents = try? JSONDecoder().decode(Contents.self, from: data), contents.version == 1 else {
            throw CodexCredentialError(issue: .unreadable)
        }
        return contents
    }

    private func save(_ contents: Contents) throws {
        do {
            try environment.credentials.setGenericPassword(
                JSONEncoder().encode(contents), service: Self.service, account: Self.keychainAccount)
        } catch { throw CodexCredentialError(issue: .credentialSaveFailed) }
    }

    // MARK: - Lock

    /// Also excludes other calls on this actor, which can interleave while `body` awaits the network.
    private func withLock<Value: Sendable>(_ body: () async throws -> Value) async throws -> Value {
        let descriptor = try await lock()
        defer {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
        return try await body()
    }

    private func lock() async throws -> Int32 {
        let deadline = ContinuousClock.now + .seconds(lockWait)
        do {
            try FileManager.default.createDirectory(at: environment.supportDirectory, withIntermediateDirectories: true)
        } catch { throw CodexCredentialError(issue: .credentialSaveFailed) }
        let descriptor = open(
            environment.codexTokenLockFile.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CodexCredentialError(issue: .credentialSaveFailed) }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard ContinuousClock.now < deadline, !Task.isCancelled else {
                close(descriptor)
                throw CodexCredentialError(issue: .credentialChanged)
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return descriptor
    }
}
