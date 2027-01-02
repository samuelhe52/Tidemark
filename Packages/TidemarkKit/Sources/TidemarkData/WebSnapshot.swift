//
//  WebSnapshot.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation

/// The complete upload allowlist. Never encode account, history or provider objects directly:
/// local IDs, email addresses and individual requests stay on the Mac. App types and model names are
/// the only free-form text that leaves it. (docs-ai 014.002)
struct WebSnapshot: Encodable {
    let version = 2
    let intervalSeconds = WebPublisher.intervalSeconds
    let capturedAt: Date
    private let plans: [Plan]
    private let history: History?

    init(
        capturedAt: Date, services: [ServiceUsage], preferences: QuotaDisplayPreferences,
        history: [UsageHistory]?, calendar: Calendar
    ) {
        self.capturedAt = capturedAt
        var numbers: [QuotaService: Int] = [:]
        plans = preferences.orderedAccounts(in: services, visibleOnly: true).map { account in
            let number = numbers[account.service, default: 0] + 1
            numbers[account.service] = number
            return Plan(
                service: account.service, number: number, tier: account.plan.flatMap { Tier($0) },
                windows: account.windows.compactMap { Window($0, capturedAt: capturedAt) })
        }
        self.history = history.map { History($0, capturedAt: capturedAt, calendar: calendar) }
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
        let durationSeconds: Int?
        let forecast: Forecast?

        init?(_ window: QuotaWindow, capturedAt: Date) {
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
            durationSeconds = window.duration.flatMap { $0 >= 1 && $0 < 1e9 ? Int($0) : nil }
            forecast = window.paceWarning(at: capturedAt).map {
                Forecast(pace: $0.pace == .rapid ? "rapid" : "fast", runsOutAt: $0.exhaustion)
            }
        }
    }

    /// The Mac decides the pace, so the page cannot disagree with the companion.
    private struct Forecast: Encodable {
        let pace: String
        let runsOutAt: Date
    }

    private struct History: Encodable {
        let latestRecordAt: Date?
        let ranges: [String: Range]

        init(_ histories: [UsageHistory], capturedAt: Date, calendar: Calendar) {
            latestRecordAt = histories.compactMap(\.latestRecordAt).max().map { min($0, capturedAt) }
            let days = UsageHistoryReader.dayFormatter(calendar)
            let hours = UsageHistoryReader.dayFormatter(calendar)
            hours.dateFormat = "yyyy-MM-dd'T'HH:mm"
            ranges = Dictionary(
                uniqueKeysWithValues: histories.map { history in
                    // Mac wall-clock labels, so the page shows the same hours and dates as the companion.
                    let formatter = history.range.bucketUnit == .hour ? hours : days
                    func rows(_ buckets: [UsageBucket], _ formatter: DateFormatter) -> [Row] {
                        buckets.map { Row(label: formatter.string(from: $0.interval.start), totals: $0.totals) }
                    }
                    return (
                        history.range.rawValue,
                        Range(
                            buckets: rows(history.buckets, formatter),
                            apps: history.apps.map { Row(label: $0.key, totals: $0.totals) },
                            models: history.models.map { Row(label: $0.displayName ?? $0.key, totals: $0.totals) },
                            days: history.range == .all ? rows(history.days, days) : nil)
                    )
                })
        }
    }

    private struct Range: Encodable {
        let buckets: [Row]
        let apps: [Row]
        let models: [Row]
        /// The all-time heat map.
        let days: [Row]?
    }

    /// `[label, requests, cost, input, output, cache write, cache read]`. An array, because keys would
    /// more than double the size of a long history.
    private struct Row: Encodable {
        let label: String
        let totals: UsageTotals

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            // The server rejects longer labels, and one odd model ID must not block every upload.
            try row.encode(String(label.prefix(100)))
            try row.encode(totals.requests)
            try row.encode((totals.costUSD * 10000).rounded() / 10000)
            try row.encode(totals.inputTokens)
            try row.encode(totals.outputTokens)
            try row.encode(totals.cacheCreationTokens)
            try row.encode(totals.cacheReadTokens)
        }
    }
}
