//
//  UsageService.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/11/3.
//

import CryptoKit
import Foundation

/// One place that turns local files, live answers and Tidemark's last-good store into usage.
///
/// Codex's and CC Switch's sign-ins stay read-only and are never renewed. An account Codex is not
/// using is read with Tidemark's own sign-in, or with a copy of the access token Codex last used.
/// Live Claude usage comes from Claude Code itself, which owns its token and its renewal.
public actor UsageService {
    private let environment: UsageEnvironment
    private let sources: LocalSources
    private let codexTokens: CodexTokenStore
    /// Access tokens the usage service answered 401 to.
    private var rejectedTokens: Set<String> = []
    /// The tokens an account had when its sign-in last failed; different ones end its wait.
    private var failedTokens: [String: Set<String>] = [:]
    /// The modification date of the `auth.json` last checked for a token to copy.
    private var copiedAuthDate: Date?
    private let jitter: @Sendable () -> Double
    private var liveEnabled: Bool
    private var gate = LiveRequestGate()
    private var lastLive: [String: LiveOutcome] = [:]
    /// The native Codex Keychain read was refused; retried only when the user asks.
    private var codexKeychainRefused = false
    /// Live Usage was turned on since the last `agy` lookup, so a cached miss is checked again.
    private var retryAgyLookup = false
    /// Codex's configured credential store, read once per refresh pass.
    private var codexStore = CodexCredentialStore.file
    private var lastCodexAccountID: String?
    /// The native Codex sign-in's user, kept with `lastCodexAccountID` for Keychain sign-ins.
    private var lastCodexIdentity: String?
    /// When the default login became the only possible writer of the statusline tap.
    private var claudeIdentity: (id: String?, since: Date)?
    private var store: [String: StoredAccount]?
    private var inFlight: Task<[ServiceUsage], Never>?

    public init(environment: UsageEnvironment = .current, liveEnabled: Bool) {
        self.init(environment: environment, liveEnabled: liveEnabled, jitter: { Double.random(in: 0.8...1.2) })
    }

    init(environment: UsageEnvironment, liveEnabled: Bool, jitter: @escaping @Sendable () -> Double) {
        self.environment = environment
        self.sources = LocalSources(environment: environment)
        self.codexTokens = CodexTokenStore(environment: environment)
        self.liveEnabled = liveEnabled
        self.jitter = jitter
    }

    public func setLiveEnabled(_ enabled: Bool) async {
        if enabled, !liveEnabled { retryAgyLookup = true }
        liveEnabled = enabled
        if !enabled { rejectedTokens.removeAll() }
    }

    /// Coalesced: concurrent callers share one in-flight refresh. Passive files every call; live
    /// requests only when enabled and the account's gate allows.
    public func refresh(userInitiated: Bool) async -> [ServiceUsage] {
        if let inFlight { return await inFlight.value }
        let task = Task { await self.performRefresh(userInitiated: userInitiated) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func performRefresh(userInitiated: Bool) async -> [ServiceUsage] {
        if userInitiated {
            codexKeychainRefused = false
            await codexTokens.allowKeychainPrompt()
        }
        if store == nil { store = SnapshotStore(url: environment.snapshotFile).load() }
        let before = store
        async let claude = claudeUsage(userInitiated: userInitiated)
        async let codex = codexUsage(userInitiated: userInitiated)
        async let gemini = geminiUsage(userInitiated: userInitiated)
        let services = [await claude, await codex] + [await gemini].compactMap { $0 }
        if let store, store != before { SnapshotStore(url: environment.snapshotFile).save(store) }
        return services
    }

    // MARK: - Claude

    private func claudeUsage(userInitiated: Bool) async -> ServiceUsage {
        let home = sources.claudeFile()
        let known = sources.claudeAccounts(defaultLogin: home.account)

        // CC Switch mirrors statusLine into managed profiles. The shared tap names no account,
        // so even a sample received after a switch is ambiguous with multiple logins. (docs-ai 013)
        let tapID = known.count == 1 && known[0].configDirectory == nil ? home.account.id : nil
        if claudeIdentity == nil || claudeIdentity?.id != tapID {
            claudeIdentity = (tapID, claudeIdentity == nil ? .distantPast : environment.now())
        }
        var accounts: [AccountUsage] = []
        // One Claude Code process at a time. Each account has its own cache, gate and last outcome.
        for account in known {
            let file = account.configDirectory.map { sources.claudeFile(in: $0) } ?? home
            // A managed profile signed in to someone else says nothing about this account.
            let matches = file.account.id == account.id
            var candidates: [Observation] = []
            if matches, let cache = file.cache,
                cache.accountUUID == nil || account.accountUUID == nil || cache.accountUUID == account.accountUUID
            {
                candidates.append(Observation(windows: cache.windows, plan: file.account.plan))
            }
            if account.id == tapID {
                let tap = Observation(windows: sources.claudeStatusline())
                if !tap.windows.isEmpty, tap.observedAt >= claudeIdentity?.since ?? .distantPast {
                    candidates.append(tap)
                }
            }
            let reading = await liveClaude(account, file: file, userInitiated: userInitiated)
            accounts.append(
                resolve(
                    id: account.id, service: .claude, email: account.email,
                    isActive: account.configDirectory == nil,
                    candidates: candidates + reading.candidates, liveIssue: reading.issue,
                    passiveIssue: file.issue ?? (matches ? nil : .unrecognized)))
        }
        return ServiceUsage(service: .claude, accounts: accounts)
    }

    // MARK: - Codex

    /// A Codex account Tidemark can name while Codex is not using it.
    private struct KnownCodexAccount {
        let key: String
        let workspace: String
        let user: String?
        let email: String?
        /// Tidemark's own sign-in for this account.
        var signInID: String?
        /// The access token in CC Switch's store, if that version saves one.
        var storedToken: String?

        var identity: CodexIdentity? { user.map { CodexIdentity(user: $0, workspace: workspace) } }
    }

    /// CC Switch's accounts, then the ones only signed in to Tidemark. An account in both is one
    /// row under CC Switch's key, which keeps its saved reading and position.
    private func knownCodexAccounts() async -> [KnownCodexAccount] {
        let signIns = await codexTokens.contents().signIns
        var known = sources.managedCodexAccounts().map { account in
            KnownCodexAccount(
                key: AccountKey.managedCodex(account.localID), workspace: account.chatGPTAccountID,
                user: account.userIdentity, email: account.email, storedToken: account.accessToken)
        }
        for signIn in signIns {
            if let index = known.firstIndex(where: { $0.identity == signIn.identity }) {
                known[index].signInID = signIn.id
            } else {
                known.append(
                    KnownCodexAccount(
                        key: AccountKey.signedInCodex(signIn.id), workspace: signIn.identity.workspace,
                        user: signIn.identity.user, email: signIn.email, signInID: signIn.id))
            }
        }
        return known
    }

    private func codexUsage(userInitiated: Bool) async -> ServiceUsage {
        codexStore = sources.codexCredentialStore()
        let known = await knownCodexAccounts()
        var activeID = lastCodexAccountID
        var identity = lastCodexIdentity
        if codexStore == .file {
            let auth = sources.codexAuthIdentity()
            activeID = auth.accountID
            identity = auth.userIdentity
        }
        // Resolve Keychain identity before choosing the account gate. Never read it in passive mode.
        if liveEnabled, codexStore != .file, let token = nativeCodexCredential() {
            activeID = token.accountID
            identity = token.userIdentity
            lastCodexAccountID = token.accountID
            lastCodexIdentity = token.userIdentity
        }
        activeID = activeID ?? sources.managedLiveCodexAccountID()
        let sameWorkspace = known.filter { $0.workspace == activeID }
        let activeKnown =
            identity.flatMap { user in sameWorkspace.first { $0.user == user } }
            // A known native user never matches a managed account by workspace alone.
            ?? (identity == nil && sameWorkspace.count == 1 ? sameWorkspace.first : nil)
        var activeKey = activeKnown?.key ?? AccountKey.codex(activeID)
        if liveEnabled { await copyActiveCodexToken(known: known) }

        // Readings saved under a workspace key. Adopt only a unique mapping with a matching email;
        // a workspace-only observation could otherwise belong to an unmanaged user of that workspace.
        for account in known {
            let oldKey = AccountKey.codex(account.workspace)
            if known.filter({ $0.workspace == account.workspace }).count == 1,
                store?[account.key] == nil, let old = store?[oldKey], let email = old.email,
                email.caseInsensitiveCompare(account.email ?? "") == .orderedSame,
                !(activeID == account.workspace && identity != nil && account.user != nil
                    && activeKnown?.key != account.key)
            {
                store?[account.key] = old
                store?[oldKey] = nil
            }
        }
        var activeCandidates: [Observation] = []
        var activeIssue: QuotaReadIssue?
        if liveEnabled {
            let reading = await live(
                accountID: activeKey, userInitiated: userInitiated, known: activeKnown, isActive: true)
            activeCandidates = reading.candidates
            activeIssue = reading.issue
            // A native credential may be the first source to reveal the workspace.
            if activeKnown == nil, let resolved = lastCodexAccountID { activeKey = AccountKey.codex(resolved) }
        }
        let rollout = sources.codexRollout()
        if let observed = rollout.windows.first?.observedAt,
            observed >= (sources.codexAuthModified() ?? .distantPast),
            sameWorkspace.count <= 1 || activeKnown != nil
        {
            activeCandidates.append(Observation(windows: rollout.windows))
        }
        var accounts = [
            resolve(
                id: activeKey, service: .codex, email: activeKnown?.email, isActive: true,
                candidates: activeCandidates, liveIssue: activeIssue, passiveIssue: rollout.issue)
        ]
        for account in known where account.key != activeKnown?.key {
            let reading = await live(accountID: account.key, userInitiated: userInitiated, known: account)
            accounts.append(
                resolve(
                    id: account.key, service: .codex, email: account.email, isActive: false,
                    candidates: reading.candidates, liveIssue: reading.issue, passiveIssue: .notObserved))
        }
        // Accounts removed while a request was in flight must disappear in this result too.
        let remaining = Set(await knownCodexAccounts().map(\.key))
        accounts.removeAll { !$0.isActive && !remaining.contains($0.id) }
        let others = accounts.dropFirst().sorted { ($0.email ?? $0.id) < ($1.email ?? $1.id) }
        return ServiceUsage(service: .codex, accounts: [accounts[0]] + others)
    }

    // MARK: - Codex sign-ins and copies

    /// Copies the active account's access token when `auth.json` has changed since the last copy.
    /// Cheap when it has not, so it can run often enough to notice a brief switch.
    public func copyChangedCodexToken() async {
        guard liveEnabled, let modified = sources.codexAuthModified(), modified != copiedAuthDate else { return }
        copiedAuthDate = modified
        codexStore = sources.codexCredentialStore()
        await copyActiveCodexToken(known: knownCodexAccounts())
    }

    /// Keeps the access token of the account Codex is using, for after the user switches away. Only
    /// accounts with a row of their own are kept; the refresh token is never copied.
    private func copyActiveCodexToken(known: [KnownCodexAccount]) async {
        guard let native = nativeCodexCredential(), let user = native.userIdentity, let workspace = native.accountID,
            let expiry = native.expiry, !rejectedTokens.contains(native.value)
        else { return }
        let identity = CodexIdentity(user: user, workspace: workspace)
        guard known.contains(where: { $0.identity == identity }) else { return }
        do { try await codexTokens.copy(native.value, expiry: expiry, for: identity) } catch {
            // Try again on the next check.
            copiedAuthDate = nil
        }
    }

    public func codexSignIns() async -> [CodexSignedInAccount] { await codexTokens.signedInAccounts() }

    /// Starts a sign-in of Tidemark's own. Show the code, then await `finishCodexSignIn`.
    public func beginCodexSignIn() async throws -> CodexSignInCode {
        try await CodexOAuthClient(environment: environment).requestCode()
    }

    /// Waits until the user approves the code, then saves the sign-in. Cancel the task to stop.
    public func finishCodexSignIn(_ code: CodexSignInCode) async throws {
        let client = CodexOAuthClient(environment: environment)
        while true {
            if let tokens = try await client.poll(code) {
                try await codexTokens.add(tokens)
                return
            }
            try await Task.sleep(for: .seconds(code.interval))
        }
    }

    /// Deletes Tidemark's tokens for the account. Codex and CC Switch stay signed in.
    public func signOutOfCodex(_ id: String) async throws { try await codexTokens.remove(id) }

    // MARK: - Gemini

    /// Nil when `agy` is not installed and no reading is stored, so users without Antigravity
    /// see no empty section.
    private func geminiUsage(userInitiated: Bool) async -> ServiceUsage? {
        let id = AccountKey.gemini
        // Only turning Live Usage on retries a miss: a manual refresh must not wait for a login
        // shell each time, since every service's reading waits with it.
        let retryMiss = liveEnabled && retryAgyLookup
        if retryMiss { retryAgyLookup = false }
        let installed = await environment.agyUsage.isInstalled(allowShellLookup: liveEnabled, retryMiss: retryMiss)
        guard installed || store?[id] != nil else { return nil }
        let reading = await liveGemini(accountID: id, userInitiated: userInitiated)
        let account = resolve(
            id: id, service: .gemini, email: nil, isActive: true,
            candidates: reading.candidates, liveIssue: reading.issue,
            passiveIssue: installed ? .notObserved : .cliUnavailable)
        return ServiceUsage(service: .gemini, accounts: [account])
    }

    // MARK: - Choosing an observation

    /// Picks the newest observation among the candidates and the stored one, and records it.
    private func resolve(
        id: String, service: QuotaService, email: String?, isActive: Bool, candidates: [Observation],
        liveIssue: QuotaReadIssue?, passiveIssue: QuotaReadIssue?
    ) -> AccountUsage {
        // A reading dated in the future (the clock was ahead) would outrank every real one until
        // the clock caught up, so it is never chosen and never kept.
        let latest = environment.now().addingTimeInterval(300)
        if let stored = store?[id], stored.observedAt > latest { store?[id] = nil }
        let stored = store?[id]
        let newest = candidates.filter { $0.observedAt <= latest }.max { $0.observedAt < $1.observedAt }
        let email = newest?.email ?? email ?? stored?.email
        let plan = newest?.plan ?? stored?.plan
        if let newest, newest.observedAt > (stored?.observedAt ?? .distantPast) {
            store?[id] = StoredAccount(email: email, plan: plan, windows: newest.windows)
        }
        let windows = store?[id]?.windows ?? []
        let issue = liveIssue ?? (windows.isEmpty ? passiveIssue ?? .missing : nil)
        return AccountUsage(
            id: id, service: service, email: email, plan: plan, isActive: isActive, windows: windows, issue: issue)
    }

    // MARK: - Live requests

    private static let codexUsageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    private enum LiveOutcome {
        case observed(Observation)
        case failed(QuotaReadIssue)
    }

    /// What a live attempt contributes to an account: an observation, an issue, or neither.
    private struct LiveReading {
        var observation: Observation?
        var issue: QuotaReadIssue?

        init(_ outcome: LiveOutcome?) {
            switch outcome {
            case .observed(let observation)?: self.observation = observation
            case .failed(let issue)?: self.issue = issue
            case nil: break
            }
        }

        var candidates: [Observation] { observation.map { [$0] } ?? [] }
    }

    private enum CredentialResult {
        case token(AccessToken)
        case failed(QuotaReadIssue)
    }

    private struct AccessToken {
        let value: String
        var expiry: Date?
        var accountID: String?
        var userIdentity: String?
    }

    /// Claude Code rewrites its usage cache only once the cache is at least this old, so a younger
    /// cache is already current. This is Claude Code's own threshold (`je = 60000` in its bundle).
    static let claudeCacheFreshness: TimeInterval = 60

    /// Live Claude usage. A cache younger than `claudeCacheFreshness` is current and is used as it
    /// is. Otherwise Claude Code is asked to refresh it, when the account's gate allows, and the
    /// result is accepted only if the cache is current afterwards. Failing that, the last outcome
    /// for this account is repeated.
    private func liveClaude(
        _ account: LocalSources.ClaudeAccount, file: LocalSources.ClaudeFile, userInitiated: Bool
    ) async -> LiveReading {
        guard liveEnabled else { return LiveReading(nil) }
        let accountID = account.id
        guard account.accountUUID != nil, file.account.id == accountID else {
            return LiveReading(.failed(.signedOut))
        }
        let now = environment.now()
        if let observation = currentClaudeReading(file, for: account, now: now) {
            // Claude Code would not rewrite a cache this young, so a run would add nothing. It
            // counts as a live reading, so it also ends any backoff and restarts the interval.
            gate.recordSuccess(accountID, now: now)
            let outcome = LiveOutcome.observed(observation)
            lastLive[accountID] = outcome
            return LiveReading(outcome)
        }
        guard gate.allows(accountID, now: now, userInitiated: userInitiated) else {
            return LiveReading(lastLive[accountID])
        }
        let run = await environment.claudeUsage.run(configDirectory: account.configDirectory)
        // Live usage was turned off during the run.
        guard liveEnabled else { return LiveReading(nil) }
        let outcome: LiveOutcome
        switch run {
        case .unavailable: outcome = fail(.cliUnavailable, key: accountID, now: now).0
        case .timedOut: outcome = fail(.requestFailed, key: accountID, now: environment.now()).0
        case .failed: outcome = fail(.cliFailed, key: accountID, now: environment.now()).0
        case .proxyUnavailable: outcome = fail(.proxyUnavailable, key: accountID, now: environment.now()).0
        case .finished:
            // Judged when the run ends. A cache Claude Code did not rewrite still counts if it is current.
            let updated = sources.claudeFile(in: account.configDirectory)
            let finished = environment.now()
            if let observation = currentClaudeReading(updated, for: account, now: finished) {
                gate.recordSuccess(accountID, now: finished)
                outcome = .observed(observation)
            } else {
                outcome = fail(.requestFailed, key: accountID, now: finished).0
            }
        }
        lastLive[accountID] = outcome
        return LiveReading(outcome)
    }

    /// The signed-in account's Claude Code usage cache, when it was written less than
    /// `claudeCacheFreshness` before `now`. A cache dated in the future is never trusted.
    private func currentClaudeReading(
        _ file: LocalSources.ClaudeFile, for account: LocalSources.ClaudeAccount, now: Date
    ) -> Observation? {
        guard file.account.id == account.id, let cache = file.cache,
            cache.accountUUID == account.accountUUID, let fetched = cache.windows.first?.observedAt
        else { return nil }
        let age = now.timeIntervalSince(fetched)
        guard age >= 0, age < Self.claudeCacheFreshness else { return nil }
        return Observation(windows: cache.windows, plan: file.account.plan)
    }

    /// Live Gemini plan usage through the Antigravity CLI (`agy`).
    private func liveGemini(accountID: String, userInitiated: Bool) async -> LiveReading {
        guard liveEnabled else { return LiveReading(nil) }
        let now = environment.now()
        guard gate.allows(accountID, now: now, userInitiated: userInitiated) else {
            return LiveReading(lastLive[accountID])
        }
        let run = await environment.agyUsage.run()
        // Live usage was turned off during the run.
        guard liveEnabled else { return LiveReading(nil) }
        let outcome: LiveOutcome
        switch run {
        case .unavailable: outcome = fail(.cliUnavailable, key: accountID, now: now).0
        case .timedOut: outcome = fail(.requestFailed, key: accountID, now: environment.now()).0
        case .proxyUnavailable: outcome = fail(.proxyUnavailable, key: accountID, now: environment.now()).0
        case .failed(_, let output):
            let answered = output.map(QuotaParser.isAgyErrorResponse) ?? false
            outcome = fail(answered ? .requestFailed : .cliFailed, key: accountID, now: environment.now()).0
        case .finished(let output):
            let finished = environment.now()
            if let windows = output.flatMap({ QuotaParser.agyUsage($0, observedAt: finished) }), !windows.isEmpty {
                gate.recordSuccess(accountID, now: finished)
                outcome = .observed(Observation(windows: windows))
            } else {
                outcome = fail(.requestFailed, key: accountID, now: finished).0
            }
        }
        lastLive[accountID] = outcome
        return LiveReading(outcome)
    }

    /// Sends one Codex live request when live usage is on and the account's gate allows;
    /// otherwise repeats the last outcome for this account. `known` is nil only for a native
    /// sign-in Tidemark has no other record of.
    private func live(
        accountID: String, userInitiated: Bool, known: KnownCodexAccount?, isActive: Bool = false
    ) async -> LiveReading {
        guard liveEnabled else { return LiveReading(nil) }
        let now = environment.now()
        if let failed = failedTokens[accountID], failed != (await availableTokens(known, isActive: isActive)) {
            failedTokens[accountID] = nil
            gate.reset(accountID)
        }
        guard known != nil || !codexKeychainRefused,
            gate.allows(accountID, now: now, userInitiated: userInitiated)
        else { return LiveReading(lastLive[accountID]) }
        let (outcome, key) =
            if let known {
                (await request(known, isActive: isActive, now: now), accountID)
            } else {
                await requestNative(accountID: accountID, now: now)
            }
        lastLive[key] = outcome
        failedTokens[key] = nil
        if case .failed(let issue) = outcome,
            [.credentialExpired, .accessDenied, .noCredential, .signedOut].contains(issue)
        {
            // Taken after the attempt, so a renewal it made does not count as a change.
            failedTokens[key] = await availableTokens(known, isActive: isActive)
        }
        return LiveReading(outcome)
    }

    /// Every token that could serve the account now, to notice when its owner replaces one.
    private func availableTokens(_ known: KnownCodexAccount?, isActive: Bool) async -> Set<String> {
        var tokens: Set<String> = []
        if isActive || known == nil, let native = nativeCodexCredential() { tokens.insert(native.value) }
        guard let known else { return tokens }
        if let stored = known.storedToken { tokens.insert(stored) }
        let contents = await codexTokens.contents()
        contents.signIns.filter { $0.id == known.signInID }.forEach { tokens.insert($0.refresh) }
        contents.copies.filter { $0.identity == known.identity }.forEach { tokens.insert($0.access) }
        return tokens
    }

    /// In order of preference: Tidemark's own sign-in, then what Codex and CC Switch hold.
    private enum TokenOrigin: CaseIterable {
        case signIn, native, stored, copy
    }

    /// Tries each token the account has, in order, until one is not rejected as unauthorized.
    private func request(_ account: KnownCodexAccount, isActive: Bool, now: Date) async -> LiveOutcome {
        var failure = CodexCredentialError(issue: isActive ? .credentialExpired : .noCredential)
        var sent = false
        for origin in TokenOrigin.allCases {
            var value: String?
            switch origin {
            case .native:
                if isActive { value = nativeCredential(serving: account, now: now)?.value }
            case .signIn:
                guard let id = account.signInID else { continue }
                do { value = try await codexTokens.accessToken(signIn: id, rejected: rejectedTokens) } catch {
                    failure = error as? CodexCredentialError ?? CodexCredentialError(issue: .requestFailed)
                    // Without backoff a failing renewal would repeat on every pass.
                    if failure.issue != .noCredential { sent = true }
                }
            case .stored:
                value = account.storedToken.flatMap { token in
                    QuotaParser.tokenExpiry(token).map { $0 > now.addingTimeInterval(60) } ?? true ? token : nil
                }
            case .copy:
                value = await codexTokens.contents().copies.first {
                    $0.identity == account.identity && $0.expiry > now.addingTimeInterval(60)
                }?.access
            }
            guard let value, !rejectedTokens.contains(value) else { continue }
            guard liveEnabled else { return .failed(.requestFailed) }
            sent = true
            if let outcome = await send(
                AccessToken(value: value, accountID: account.workspace), key: account.key, now: now)
            {
                return outcome
            }
        }
        if sent { return fail(failure.issue, key: account.key, now: now, retryAfter: failure.retryAfter).0 }
        gate.recordNoRequest(account.key, now: now)
        return .failed(failure.issue)
    }

    /// Reads the native sign-in's usage. Returns the outcome and the account key it was recorded
    /// under: the token can name a different account than the caller expected, and its gate and
    /// outcome belong to that account.
    private func requestNative(accountID: String, now: Date) async -> (LiveOutcome, String) {
        let token: AccessToken
        switch codexCredential() {
        case .token(let value): token = value
        case .failed(let issue):
            if issue == .accessDenied { codexKeychainRefused = true }
            return fail(issue, key: accountID, now: now)
        }
        var key = accountID
        if let resolved = token.accountID {
            lastCodexAccountID = resolved
            lastCodexIdentity = token.userIdentity
            key = AccountKey.codex(resolved)
        }
        if let expiry = token.expiry, expiry <= now.addingTimeInterval(60) {
            gate.recordNoRequest(key, now: now)
            return (.failed(.credentialExpired), key)
        }
        return (await send(token, key: key, now: now) ?? fail(.accessDenied, key: key, now: now).0, key)
    }

    /// Nil when the token was rejected as unauthorized; the caller may have another.
    private func send(_ token: AccessToken, key: String, now: Date) async -> LiveOutcome? {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await environment.transport.data(
                for: Self.usageRequest(token: token), followRedirects: true)
        } catch {
            return fail(error is UsageProxyError ? .proxyUnavailable : .requestFailed, key: key, now: now).0
        }
        switch response.statusCode {
        case 200..<300:
            guard let observation = observation(data: data), !observation.windows.isEmpty
            else { return fail(.requestFailed, key: key, now: now).0 }
            gate.recordSuccess(key, now: now)
            return .observed(observation)
        case 401:
            rejectedTokens.insert(token.value)
            return nil
        case 403:
            return fail(.accessDenied, key: key, now: now).0
        case 429:
            let retry = LiveRequestGate.retryAfter(response.value(forHTTPHeaderField: "Retry-After"), now: now)
            return fail(.rateLimited, key: key, now: now, retryAfter: retry).0
        default:
            return fail(.requestFailed, key: key, now: now).0
        }
    }

    /// Records the failure against the account's gate.
    private func fail(
        _ issue: QuotaReadIssue, key: String, now: Date, retryAfter: TimeInterval? = nil
    ) -> (LiveOutcome, String) {
        gate.recordFailure(key, now: now, retryAfter: retryAfter, jitter: jitter())
        return (.failed(issue), key)
    }

    private static func usageRequest(token: AccessToken) -> URLRequest {
        var request = URLRequest(url: codexUsageURL)
        if let account = token.accountID { request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id") }
        request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        return request
    }

    /// The usage answer as an observation; nil when it is not a usage object.
    private func observation(data: Data) -> Observation? {
        QuotaParser.codexUsage(data, observedAt: environment.now()).map {
            Observation(windows: $0.windows, email: $0.email, plan: $0.plan)
        }
    }

    // MARK: - Credentials (read-only)

    /// The native Codex sign-in, unless a Keychain read was refused; a refusal is remembered
    /// until the user asks to retry, so a denied prompt never reappears on its own.
    private func nativeCodexCredential() -> AccessToken? {
        guard !codexKeychainRefused else { return nil }
        switch codexCredential() {
        case .token(let token): return token
        case .failed(let issue):
            if issue == .accessDenied { codexKeychainRefused = true }
            return nil
        }
    }

    /// The native sign-in when it may serve `account`. A known native user never serves an account
    /// whose user is unknown or different.
    private func nativeCredential(serving account: KnownCodexAccount, now: Date) -> AccessToken? {
        guard let native = nativeCodexCredential(),
            native.accountID == account.workspace, native.userIdentity == account.user,
            native.expiry.map({ $0 > now.addingTimeInterval(60) }) ?? true
        else { return nil }
        return native
    }

    /// Codex's sign-in from the store its configuration names: `auth.json`, the Keychain, or both.
    private func codexCredential() -> CredentialResult {
        var data: Data?
        if codexStore.usesKeychain {
            do {
                data = try environment.credentials.genericPassword(
                    service: "Codex Auth", account: codexKeychainAccount())
            } catch {
                return .failed(.accessDenied)
            }
        }
        if data == nil, codexStore.mayUseFile {
            data = try? LocalSources.bounded(environment.codexAuthFile, maximumBytes: 1024 * 1024)
        }
        guard let data, let root = QuotaParser.object(data) else { return .failed(.signedOut) }
        guard (root["auth_mode"] as? String).map({ $0.lowercased() == "chatgpt" }) ?? true,
            let tokenFields = root["tokens"] as? [String: Any],
            let value = tokenFields["access_token"] as? String, !value.isEmpty
        else { return .failed(.signedOut) }
        return .token(
            AccessToken(
                value: value, expiry: QuotaParser.tokenExpiry(value), accountID: tokenFields["account_id"] as? String,
                userIdentity: (tokenFields["id_token"] as? String).flatMap(QuotaParser.tokenIdentity)))
    }

    /// `cli|<first 16 hex of SHA-256(codex home)>`, the account Codex files its Keychain item under.
    private func codexKeychainAccount() -> String {
        var path = environment.codexHome.resolvingSymlinksInPath().standardizedFileURL.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return "cli|\(digest.prefix(16))"
    }
}

/// One reading: windows that were observed together, with the identity it reported.
struct Observation: Equatable {
    var windows: [QuotaWindow]
    var email: String? = nil
    var plan: String? = nil

    var observedAt: Date { windows.map(\.observedAt).max() ?? .distantPast }
}
