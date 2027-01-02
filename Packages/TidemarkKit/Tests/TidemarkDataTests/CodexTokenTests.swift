//
//  CodexTokenTests.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/12/23.
//

import Darwin
import Foundation
import Testing

@testable import TidemarkData

/// Which token serves which Codex account, and that nobody else's sign-in is spent or rewritten.
struct CodexTokenTests {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)
    private static let ccStore = ".cc-switch/codex_oauth_auth.json"

    // MARK: - Copies

    @Test func activeAccountsTokenIsCopiedAndServesItAfterASwitch() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        // Two users share a workspace, so only the user tells them apart.
        let alice = Self.token("alice", "shared", expiry: now + 86400)
        let bob = Self.token("bob", "shared", expiry: now + 86400)
        try fixture.write(Self.accounts(["alice": "shared", "bob": "shared"]), to: Self.ccStore)
        let before = try Data(contentsOf: fixture.home.appending(path: Self.ccStore))
        try fixture.write(Self.auth(alice, workspace: "shared"), to: ".codex/auth.json")
        fixture.transport.respond = { request in
            (200, Self.usage(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(alice)" ? 10 : 65))
        }
        let service = fixture.service(live: true, clock: clock)
        let first = try #require(await service.refresh(userInitiated: false).last?.accounts)
        #expect(first.map(\.id) == ["codex:managed:alice", "codex:managed:bob"])
        #expect(first.last?.issue == .noCredential)

        try fixture.write(Self.auth(bob, workspace: "shared"), to: ".codex/auth.json")
        clock.now = now + 400
        let second = try #require(await service.refresh(userInitiated: false).last?.accounts)
        #expect(second.map(\.id) == ["codex:managed:bob", "codex:managed:alice"])
        #expect(second.map { $0.windows.first?.usedPercent } == [65, 10])
        #expect(second.allSatisfy { $0.issue == nil })
        #expect(second.last?.windows.first?.observedAt == clock.now)

        #expect(fixture.transport.requests.allSatisfy { $0.url?.host == "chatgpt.com" })
        #expect(try Data(contentsOf: fixture.home.appending(path: Self.ccStore)) == before)
        let item = String(data: try #require(fixture.credentials.items[CodexTokenStore.service]), encoding: .utf8)
        #expect(item?.contains("codex-refresh") == false)
        let snapshots = try String(
            contentsOf: fixture.home.appending(path: "Library/Application Support/Tidemark/usage-snapshots.json"),
            encoding: .utf8)
        #expect(!snapshots.contains(alice) && !snapshots.contains(bob))
    }

    @Test func aBriefSwitchBetweenRefreshesIsCopied() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.accounts(["alice": "a", "bob": "b"]), to: Self.ccStore)
        fixture.transport.respond = { _ in (200, Self.usage(20)) }
        let service = fixture.service(live: true, now: now)
        for (user, workspace) in [("alice", "a"), ("bob", "b")] {
            try fixture.write(
                Self.auth(Self.token(user, workspace, expiry: now + 86400), workspace: workspace),
                to: ".codex/auth.json")
            await service.copyChangedCodexToken()
        }
        let accounts = try #require(await service.refresh(userInitiated: false).last?.accounts)
        #expect(accounts.count == 2 && accounts.allSatisfy { $0.windows.first?.usedPercent == 20 })
    }

    @Test func expiredCopyIsNeverSent() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        try fixture.write(Self.accounts(["alice": "a", "bob": "b"]), to: Self.ccStore)
        try fixture.write(
            Self.auth(Self.token("alice", "a", expiry: now + 3600), workspace: "a"), to: ".codex/auth.json")
        fixture.transport.respond = { _ in (200, Self.usage(20)) }
        let service = fixture.service(live: true, clock: clock)
        _ = await service.refresh(userInitiated: false)
        clock.now = now + 7200
        try fixture.write(
            Self.auth(Self.token("bob", "b", expiry: now + 86400), workspace: "b"), to: ".codex/auth.json")
        let alice = await service.refresh(userInitiated: false).last?.accounts.last
        #expect(alice?.id == "codex:managed:alice" && alice?.issue == .noCredential)
        #expect(fixture.transport.requests.count == 2)
    }

    // MARK: - Tidemark's own sign-ins

    @Test func ownSignInRenewsItselfAndLeavesCCSwitchAlone() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        try fixture.write(Self.accounts(["alice": "a"]), to: Self.ccStore)
        let before = try Data(contentsOf: fixture.home.appending(path: Self.ccStore))
        try Self.signIn(fixture, ["alice": "a", "carol": "c"], expiry: now + 3600)
        fixture.transport.respond = { request in
            if request.url?.host == "auth.openai.com" {
                let user = Self.form(request).contains("own-refresh-alice") ? "alice" : "carol"
                return (
                    200, Self.tokens(user, user == "alice" ? "a" : "c", refresh: "rotated-\(user)", expiry: now + 90000)
                )
            }
            return (200, Self.usage(request.value(forHTTPHeaderField: "ChatGPT-Account-Id") == "a" ? 30 : 40))
        }
        let service = fixture.service(live: true, clock: clock)
        _ = await service.refresh(userInitiated: false)
        #expect(!fixture.transport.requests.contains { $0.url?.host == "auth.openai.com" })
        clock.now = now + 7200
        let accounts = try #require(await service.refresh(userInitiated: false).last?.accounts)
        // Alice is one row under CC Switch's key; Carol exists only in Tidemark.
        let used = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.windows.first?.usedPercent) })
        #expect(used["codex:managed:alice"] == 30 && used["codex:tidemark:carol"] == 40)
        #expect(try Self.contents(fixture).signIns.map(\.refresh).sorted() == ["rotated-alice", "rotated-carol"])
        #expect(!fixture.transport.requests.contains { Self.form($0).contains("cc-refresh") })
        #expect(try Data(contentsOf: fixture.home.appending(path: Self.ccStore)) == before)
    }

    @Test func ownSignInIsPreferredEvenForTheAccountCodexIsUsing() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.accounts(["alice": "a"]), to: Self.ccStore)
        try fixture.write(
            Self.auth(Self.token("alice", "a", expiry: now + 7200), workspace: "a"), to: ".codex/auth.json")
        try Self.signIn(fixture, ["alice": "a"], expiry: now + 3600)
        let own = Self.token("alice", "a", expiry: now + 3600)
        fixture.transport.respond = { _ in (200, Self.usage(20)) }
        let accounts = await fixture.service(live: true, now: now).refresh(userInitiated: false).last?.accounts
        #expect(accounts?.map(\.id) == ["codex:managed:alice"] && accounts?.first?.isActive == true)
        #expect(
            fixture.transport.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer \(own)"])
    }

    @Test func unauthorizedTokenFallsBackToTheNextOne() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.accounts(["alice": "a"]), to: Self.ccStore)
        try Self.signIn(fixture, ["alice": "a"], expiry: now + 3600)
        var contents = try Self.contents(fixture)
        let copy = Self.token("alice", "a", expiry: now + 86400)
        contents.copies = [.init(identity: .init(user: "alice", workspace: "a"), access: copy, expiry: now + 86400)]
        fixture.credentials.items[CodexTokenStore.service] = try JSONEncoder().encode(contents)
        fixture.transport.respond = { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer \(copy)"
                ? (200, Self.usage(55)) : (401, Data())
        }
        let alice = await fixture.service(live: true, now: now).refresh(userInitiated: false).last?.accounts
            .first { $0.id == "codex:managed:alice" }
        #expect(alice?.windows.first?.usedPercent == 55 && alice?.issue == nil)
    }

    @Test func rejectedRefreshTokenIsSentOnceAndANewSignInEndsTheWait() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        try Self.signIn(fixture, ["alice": "a"], expiry: now - 10)
        fixture.transport.respond = { request in
            request.url?.host == "auth.openai.com"
                ? (401, Data(#"{"error":{"code":"refresh_token_reused"}}"#.utf8)) : (200, Self.usage(12))
        }
        let service = fixture.service(live: true, clock: clock)
        func alice(_ services: [ServiceUsage]) -> AccountUsage? {
            services.last?.accounts.first { $0.id == "codex:tidemark:alice" }
        }
        #expect(alice(await service.refresh(userInitiated: true))?.issue == .credentialExpired)
        #expect(await service.codexSignIns().map(\.isExpired) == [true])
        clock.now = now + 4000
        _ = await service.refresh(userInitiated: true)
        #expect(fixture.transport.requests.filter { $0.url?.host == "auth.openai.com" }.count == 1)

        // One second later, well inside the backoff.
        clock.now = now + 4001
        try Self.signIn(fixture, ["alice": "a"], expiry: now + 90000, refresh: "new")
        let renewed = alice(await service.refresh(userInitiated: false))
        #expect(renewed?.issue == nil && renewed?.windows.first?.usedPercent == 12)
        #expect(await service.codexSignIns().map(\.isExpired) == [false])
    }

    @Test func newTokenDoesNotShortenARateLimit() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        try Self.signIn(fixture, ["alice": "a"], expiry: now + 90000)
        fixture.transport.respond = { _ in (429, Data()) }
        let service = fixture.service(live: true, clock: clock)
        _ = await service.refresh(userInitiated: true)
        try Self.signIn(fixture, ["alice": "a"], expiry: now + 90000, refresh: "new")
        clock.now = now + 5
        _ = await service.refresh(userInitiated: true)
        #expect(fixture.transport.requests.filter { $0.url?.host == "chatgpt.com" }.count == 1)
    }

    @Test func failedSaveRetriesTheWriteWithoutReplayingTheSpentToken() async throws {
        let fixture = try Fixture()
        try Self.signIn(fixture, ["alice": "a"], expiry: now - 10)
        fixture.transport.respond = { _ in (200, Self.tokens("alice", "a", refresh: "rotated", expiry: now + 90000)) }
        let store = CodexTokenStore(environment: environment(fixture))
        fixture.credentials.isReadOnly = true
        await #expect(throws: CodexCredentialError(issue: .credentialSaveFailed)) {
            _ = try await store.accessToken(signIn: "alice", rejected: [])
        }
        fixture.credentials.isReadOnly = false
        _ = try await store.accessToken(signIn: "alice", rejected: [])
        #expect(fixture.transport.requests.count == 1)
        #expect(try Self.contents(fixture).signIns.map(\.refresh) == ["rotated"])
    }

    @Test func anotherProcessHoldingTheLockPreventsARenewal() async throws {
        let fixture = try Fixture()
        let environment = environment(fixture)
        try FileManager.default.createDirectory(at: environment.supportDirectory, withIntermediateDirectories: true)
        let descriptor = open(environment.codexTokenLockFile.path, O_CREAT | O_RDWR, 0o600)
        defer { close(descriptor) }
        #expect(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
        try Self.signIn(fixture, ["alice": "a"], expiry: now - 10)
        let store = CodexTokenStore(environment: environment, lockWait: 0)
        await #expect(throws: CodexCredentialError(issue: .credentialChanged)) {
            _ = try await store.accessToken(signIn: "alice", rejected: [])
        }
        #expect(fixture.transport.requests.isEmpty)
    }

    @Test func turningLiveOffDuringARenewalSavesItButSendsNoUsageRequest() async throws {
        let fixture = try Fixture()
        try Self.signIn(fixture, ["alice": "a"], expiry: now - 10)
        let transport = PausedRenewalTransport(
            answer: Self.tokens("alice", "a", refresh: "rotated", expiry: now + 90000))
        var environment = environment(fixture)
        environment.transport = transport
        let service = UsageService(environment: environment, liveEnabled: true)
        let refresh = Task { await service.refresh(userInitiated: true) }
        await transport.waitUntilStarted()
        await service.setLiveEnabled(false)
        await transport.finish()
        _ = await refresh.value
        #expect(await transport.count == 1)
        #expect(try Self.contents(fixture).signIns.map(\.refresh) == ["rotated"])
    }

    // MARK: - Signing in and out

    @Test func deviceSignInWaitsForApprovalThenKeepsTheAccountsID() async throws {
        let fixture = try Fixture()
        try Self.signIn(fixture, ["alice": "a"], expiry: now - 10)
        let polls = Clock(now)
        fixture.transport.respond = { request in
            switch request.url?.path {
            case "/api/accounts/deviceauth/usercode":
                return (200, Data(#"{"device_auth_id":"device","user_code":"ABCD-EFGH","interval":"1"}"#.utf8))
            case "/api/accounts/deviceauth/token":
                if polls.now == now {
                    polls.now = now + 1
                    return (403, Data())
                }
                return (200, Data(#"{"authorization_code":"code","code_verifier":"verifier"}"#.utf8))
            default:
                #expect(Self.form(request).contains("code_verifier=verifier"))
                return (200, Self.tokens("alice", "a", refresh: "signed-in", expiry: now + 90000))
            }
        }
        let service = fixture.service(live: false, now: now)
        let code = try await service.beginCodexSignIn()
        #expect(code.userCode == "ABCD-EFGH" && code.interval == 1)
        try await service.finishCodexSignIn(code)
        let signIns = try Self.contents(fixture).signIns
        #expect(signIns.map(\.id) == ["alice"] && signIns.map(\.refresh) == ["signed-in"])
        #expect(signIns.first?.email == "alice@example.com")
        try await service.signOutOfCodex("alice")
        #expect(await service.codexSignIns().isEmpty)
    }

    @Test func unapprovedCodeExpires() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        fixture.transport.respond = { _ in
            (200, Data(#"{"device_auth_id":"device","user_code":"ABCD-EFGH","interval":"1"}"#.utf8))
        }
        let service = fixture.service(live: false, clock: clock)
        let code = try await service.beginCodexSignIn()
        clock.now = now + 901
        await #expect(throws: CodexSignInError.expired) { try await service.finishCodexSignIn(code) }
    }

    @Test func unreadableTokensAreNeverOverwritten() async throws {
        let fixture = try Fixture()
        let newer = Data(#"{"version":2,"signIns":[],"copies":[]}"#.utf8)
        fixture.credentials.items[CodexTokenStore.service] = newer
        let store = CodexTokenStore(environment: environment(fixture))
        let tokens = CodexOAuthClient.Tokens(
            access: Self.token("alice", "a", expiry: now + 3600), refresh: "r", idToken: nil, expiry: now + 3600)
        await #expect(throws: CodexSignInError.saveFailed) { try await store.add(tokens) }
        fixture.credentials.denied = [CodexTokenStore.service]
        await #expect(throws: CodexSignInError.saveFailed) { try await store.add(tokens) }
        #expect(fixture.credentials.items[CodexTokenStore.service] == newer)
    }

    // MARK: - Which account is active

    @Test func workspaceMatchDoesNotMarkADifferentUserAsActive() async throws {
        let fixture = try Fixture()
        try fixture.write(
            Self.auth(Self.token("unmanaged", "shared", expiry: now + 7200), workspace: "shared"),
            to: ".codex/auth.json")
        try fixture.write(Self.accounts(["managed": "shared"]), to: Self.ccStore)
        try fixture.write(
            #"{"codex:shared":{"email":"unmanaged@example.com","windows":[{"id":"seven_day","usedPercent":33,"observedAt":1797990000,"source":"live"}]}}"#,
            to: "Library/Application Support/Tidemark/usage-snapshots.json")
        let accounts = try #require(
            await fixture.service(live: false, now: now).refresh(userInitiated: true).last?.accounts)
        #expect(accounts.map(\.id) == ["codex:shared", "codex:managed:managed"])
        #expect(accounts.map(\.isActive) == [true, false])
        #expect(accounts[0].windows.first?.usedPercent == 33 && accounts[1].windows.isEmpty)
    }

    @Test func managedAccountWithoutIdentityIsNotTheKnownNativeUser() async throws {
        let fixture = try Fixture()
        try fixture.write(
            Self.auth(Self.token("bob", "shared", expiry: now + 7200), workspace: "shared"), to: ".codex/auth.json")
        try fixture.write(
            #"{"version":2,"accounts":{"alice":{"chatgpt_account_id":"shared","refresh_token":"r"}}}"#, to: Self.ccStore
        )
        let accounts = try #require(
            await fixture.service(live: false, now: now).refresh(userInitiated: true).last?.accounts)
        #expect(accounts.map(\.id) == ["codex:shared", "codex:managed:alice"])
        #expect(accounts.map(\.isActive) == [true, false])
    }

    @Test func deniedKeychainIsNotAskedAgainOnAutomaticRefresh() async throws {
        let fixture = try Fixture()
        let clock = Clock(now)
        try fixture.write(#"cli_auth_credentials_store = "keyring""#, to: ".codex/config.toml")
        fixture.credentials.denied = ["Codex Auth", CodexTokenStore.service]
        let service = fixture.service(live: true, clock: clock)
        _ = await service.refresh(userInitiated: false)
        clock.now = now + 60
        _ = await service.refresh(userInitiated: false)
        #expect(fixture.credentials.reads.sorted() == ["Codex Auth", CodexTokenStore.service].sorted())
    }

    // MARK: - Helpers

    private func environment(_ fixture: Fixture) -> UsageEnvironment {
        UsageEnvironment(
            home: fixture.home, codexHome: fixture.home.appending(path: ".codex"),
            ccSwitchHome: fixture.home.appending(path: ".cc-switch"),
            supportDirectory: fixture.home.appending(path: "Library/Application Support/Tidemark"),
            credentials: fixture.credentials, transport: fixture.transport,
            claudeUsage: fixture.claudeUsage, agyUsage: fixture.agyUsage, now: { now })
    }

    /// CC Switch's store with one account per user, as version 4.0.60 writes it.
    private static func accounts(_ workspaces: [String: String]) -> String {
        let rows = workspaces.map { user, workspace in
            #""\#(user)":{"account_id":"\#(user)","chatgpt_account_id":"\#(workspace)","email":"\#(user)@example.com","refresh_token":"cc-refresh-\#(user)","id_token":"\#(token(user, workspace, expiry: .distantPast))"}"#
        }
        return #"{"version":2,"accounts":{\#(rows.joined(separator: ","))}}"#
    }

    private static func auth(_ token: String, workspace: String) -> String {
        #"{"auth_mode":"chatgpt","tokens":{"access_token":"\#(token)","id_token":"\#(token)","refresh_token":"codex-refresh","account_id":"\#(workspace)"}}"#
    }

    /// Puts sign-ins in the Keychain item, with the user name as their ID.
    private static func signIn(
        _ fixture: Fixture, _ workspaces: [String: String], expiry: Date, refresh: String? = nil
    ) throws {
        let signIns = workspaces.map { user, workspace in
            CodexTokenStore.SignIn(
                id: user, identity: .init(user: user, workspace: workspace), email: "\(user)@example.com",
                refresh: refresh ?? "own-refresh-\(user)", access: token(user, workspace, expiry: expiry),
                expiry: expiry)
        }
        fixture.credentials.items[CodexTokenStore.service] = try JSONEncoder().encode(
            CodexTokenStore.Contents(signIns: signIns))
    }

    private static func contents(_ fixture: Fixture) throws -> CodexTokenStore.Contents {
        try JSONDecoder().decode(
            CodexTokenStore.Contents.self, from: #require(fixture.credentials.items[CodexTokenStore.service]))
    }

    private static func form(_ request: URLRequest) -> String {
        String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
    }

    private static func tokens(_ user: String, _ workspace: String, refresh: String, expiry: Date) -> Data {
        let token = token(user, workspace, expiry: expiry)
        return Data(#"{"access_token":"\#(token)","id_token":"\#(token)","refresh_token":"\#(refresh)"}"#.utf8)
    }

    private static func token(_ user: String, _ workspace: String, expiry: Date) -> String {
        let claims: [String: Any] = [
            "sub": user, "exp": max(1, expiry.timeIntervalSince1970), "email": "\(user)@example.com",
            "https://api.openai.com/auth": ["chatgpt_user_id": user, "chatgpt_account_id": workspace]
        ]
        let payload = try! JSONSerialization.data(withJSONObject: claims, options: .sortedKeys).base64EncodedString()
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        return "e30.\(payload).sig"
    }

    private static func usage(_ used: Int) -> Data {
        Data(#"{"rate_limit":{"primary_window":{"used_percent":\#(used),"limit_window_seconds":604800}}}"#.utf8)
    }
}

private actor PausedRenewalTransport: HTTPTransport {
    private let answer: Data
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var count = 0

    init(answer: Data) { self.answer = answer }

    func data(for request: URLRequest, followRedirects: Bool) async throws -> (Data, HTTPURLResponse) {
        count += 1
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            waiter?.resume()
            waiter = nil
        }
        return (answer, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}
