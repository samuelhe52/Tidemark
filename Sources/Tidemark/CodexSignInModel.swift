//
//  CodexSignInModel.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/12/23.
//

import AppKit
import Observation
import TidemarkData

/// The Codex accounts signed in to Tidemark itself, and the sign-in in progress.
@Observable @MainActor
final class CodexSignInModel {
    enum Phase: Equatable {
        case idle, requestingCode
        case waiting(CodexSignInCode)
    }

    private(set) var accounts: [CodexSignedInAccount] = []
    private(set) var phase = Phase.idle
    private(set) var error: LocalizedStringResource?
    /// Runs after an account was added or removed.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let service: UsageService
    @ObservationIgnored private var task: Task<Void, Never>?

    init(service: UsageService) { self.service = service }

    func reload() async { accounts = await service.codexSignIns() }

    func signIn() {
        guard task == nil else { return }
        error = nil
        phase = .requestingCode
        task = Task {
            do {
                let code = try await service.beginCodexSignIn()
                try Task.checkCancellation()
                phase = .waiting(code)
                try await service.finishCodexSignIn(code)
                await changed()
            } catch is CancellationError {
                // `cancel` already reset the state, and another sign-in may be running.
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = Self.message(error)
            }
            guard !Task.isCancelled else { return }
            phase = .idle
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func signOut(_ account: CodexSignedInAccount) {
        error = nil
        Task {
            do { try await service.signOutOfCodex(account.id) } catch { self.error = Self.message(error) }
            await changed()
        }
    }

    func copyCodeAndOpenPage(_ code: CodexSignInCode) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code.userCode, forType: .string)
        NSWorkspace.shared.open(code.verificationURL)
    }

    private func changed() async {
        await reload()
        onChange?()
    }

    private static func message(_ error: any Error) -> LocalizedStringResource {
        switch error as? CodexSignInError {
        case .expired: "The code expired. Sign in again to get a new one."
        case .network: "Couldn't reach OpenAI. Check the network or proxy."
        case .proxyUnavailable: "Couldn't use the configured proxy. Check its address and proxy type."
        case .saveFailed: "Couldn't update Tidemark's Keychain item. Check Keychain access and try again."
        case .unavailable, nil: "OpenAI didn't complete the sign-in. Try again later."
        }
    }
}
