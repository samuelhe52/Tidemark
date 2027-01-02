//
//  WebDashboardModel.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation
import Observation
import TidemarkData

/// Shares the companion's refresh clock, not the Live Usage switch.
@Observable @MainActor
final class WebDashboardModel {
    private(set) var server: DashboardOrigin?
    private(set) var isEnabled: Bool
    private(set) var isSaving = false
    private(set) var lastUpload: Date?
    private(set) var error: LocalizedStringResource?
    @ObservationIgnored var onEnable: (() -> Void)?

    private let defaults: UserDefaults
    private let publisher: WebPublisher
    private let upload = SingleFlight()
    @ObservationIgnored private var secondsUntilUpload = 0

    init(environment: UsageEnvironment, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        publisher = WebPublisher(environment: environment)
        let saved = defaults.string(forKey: DefaultsKey.dashboardServer).flatMap(DashboardOrigin.init)
        server = saved
        isEnabled = saved != nil && defaults.bool(forKey: DefaultsKey.dashboardUploads)
    }

    /// An empty key reuses a saved key only for the same server.
    func enable(_ origin: DashboardOrigin, key: String) async {
        guard !isSaving, !isEnabled, !key.isEmpty || origin == server else { return }
        isSaving = true
        defer { isSaving = false }
        if !key.isEmpty {
            do {
                try await publisher.saveKey(key, for: origin)
            } catch {
                self.error = "Couldn't save the upload key. Check Keychain access."
                return
            }
        }
        if server != origin { lastUpload = nil }
        server = origin
        defaults.set(origin.url.absoluteString, forKey: DefaultsKey.dashboardServer)
        isEnabled = true
        defaults.set(true, forKey: DefaultsKey.dashboardUploads)
        error = nil
        onEnable?()
    }

    func disable() {
        isEnabled = false
        defaults.set(false, forKey: DefaultsKey.dashboardUploads)
        error = nil
        suspend()
    }

    func suspend() {
        upload.cancel()
        secondsUntilUpload = 0
    }

    /// Count the scheduled minute ticks only, never hover or manual refreshes.
    func minuteElapsed() {
        if secondsUntilUpload > 0 { secondsUntilUpload -= 60 }
    }

    var isDue: Bool { isEnabled && secondsUntilUpload == 0 && !upload.isRunning }

    func publish(
        _ services: [ServiceUsage], preferences: QuotaDisplayPreferences,
        month: Result<UsageHistory, UsageHistoryIssue>?
    ) {
        guard isDue, let server else { return }
        secondsUntilUpload = WebPublisher.intervalSeconds
        upload.run(
            queueIfBusy: false,
            { [publisher] in
                await publisher.upload(to: server, services: services, preferences: preferences, month: month)
            },
            then: { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let date):
                    self.lastUpload = date
                    self.error = nil
                case .failure(.unauthorized):
                    self.disable()
                    self.error = "The server refused the upload key. Enter a new key to resume."
                case .failure(.keychain):
                    self.disable()
                    self.error = "Couldn't read the upload key. Check Keychain access or enter a new key."
                case .failure(.rejected):
                    self.error = "The server rejected the snapshot. Check the server version and the Mac's clock."
                case .failure(.network):
                    self.error =
                        "Couldn't upload usage. Check the connection and proxy. Tidemark will retry in 5 minutes."
                }
            })
    }
}
