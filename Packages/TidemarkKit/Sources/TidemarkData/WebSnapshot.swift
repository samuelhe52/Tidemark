//
//  WebSnapshot.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation

/// The complete upload allowlist. Never encode account, history or provider objects directly:
/// local IDs, email addresses, request details and free-form labels stay on the Mac. (docs-ai 014)
struct WebSnapshot: Encodable {
    let version = 1
    let intervalSeconds = WebPublisher.intervalSeconds
    let capturedAt: Date
    private let plans: [Plan]
    private let days: [Day]?

    init(
        capturedAt: Date, services: [ServiceUsage], preferences: QuotaDisplayPreferences,
        month: UsageHistory?, calendar: Calendar
    ) {
        self.capturedAt = capturedAt
        var numbers: [QuotaService: Int] = [:]
        plans = preferences.orderedAccounts(in: services, visibleOnly: true).map { account in
            let number = numbers[account.service, default: 0] + 1
            numbers[account.service] = number
            return Plan(
                service: account.service, number: number, tier: account.plan.flatMap { Tier($0) },
                windows: account.windows.compactMap(Window.init))
        }
        days = month.map { history in
            let formatter = UsageHistoryReader.dayFormatter(calendar)
            return history.buckets.map { bucket in
                let totals = bucket.totals
                return Day(
                    date: formatter.string(from: bucket.interval.start), input: totals.inputTokens,
                    output: totals.outputTokens, cacheWrite: totals.cacheCreationTokens,
                    cacheRead: totals.cacheReadTokens)
            }
        }
    }

    private struct Plan: Encodable {
        let service: QuotaService
        let number: Int
        let tier: Tier?
        let windows: [Window]
    }

    private enum Tier: String, Encodable {
        case free, go, plus, pro, prolite, max, team, business, enterprise, edu

        init?(_ name: String) {
            let value = name.lowercased()
            self.init(rawValue: value == "pro_lite" ? "prolite" : value)
        }
    }

    private struct Window: Encodable {
        let kind: String
        let usedPercent: Double?
        let observedAt: Date
        let resetsAt: Date?

        init?(_ window: QuotaWindow) {
            if QuotaWindow.namedDurations[window.id] != nil || window.weeklyModel != nil || window.agyGroup != nil
                || window.id == "primary" || window.id == "secondary"
            {
                kind = window.id
            } else if let seconds = window.duration, seconds >= 1, seconds < 1e9 {
                kind = "window_\(Int(seconds))"
            } else {
                return nil
            }
            usedPercent = window.usedPercent
            observedAt = window.observedAt
            resetsAt = window.resetsAt
        }
    }

    private struct Day: Encodable {
        let date: String
        let input: Int
        let output: Int
        let cacheWrite: Int
        let cacheRead: Int
    }
}
