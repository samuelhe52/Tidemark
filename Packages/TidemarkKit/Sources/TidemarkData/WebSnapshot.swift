//
//  WebSnapshot.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation

/// The allowlist for both full and incremental uploads.
///
/// Never encode account, history or provider objects directly: local IDs, email addresses and individual
/// requests stay on the Mac. Only app types and model names can contain free-form text (docs-ai 014.002).
struct WebSnapshot: Encodable {
    let version = 2
    let intervalSeconds = WebPublisher.intervalSeconds
    let capturedAt: Date
    private let plans: [Plan]
    private var history: History?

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

    /// Plans and metadata always replace the previous values, including absent history.
    func delta(from base: WebSnapshot) -> WebSnapshot {
        guard var history, let previous = base.history else { return self }
        var changes: [String: Range] = [:]
        for (name, range) in history.ranges {
            if let old = previous.ranges[name] {
                changes[name] = range.delta(from: old)
            } else {
                changes[name] = range
            }
        }
        history.ranges = changes
        var patch = self
        patch.history = history
        return patch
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
        var ranges: [String: Range]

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
                        buckets.map { .value(formatter.string(from: $0.interval.start), $0.totals) }
                    }
                    return (
                        history.range.rawValue,
                        Range(
                            buckets: rows(history.buckets, formatter),
                            apps: history.apps.map { .value($0.key, $0.totals) },
                            models: history.models.map { .value($0.displayName ?? $0.key, $0.totals) },
                            days: history.range == .all ? rows(history.days, days) : nil)
                    )
                })
        }
    }

    private struct Range: Encodable {
        let buckets: [Row]?
        let apps: [Row]?
        let models: [Row]?
        /// The all-time heat map.
        let days: [Row]?

        func delta(from base: Range) -> Range? {
            let changes = Range(
                buckets: Row.changes(buckets, from: base.buckets),
                apps: Row.changes(apps, from: base.apps),
                models: Row.changes(models, from: base.models),
                days: Row.changes(days, from: base.days))
            return changes.buckets == nil && changes.apps == nil && changes.models == nil && changes.days == nil
                ? nil : changes
        }
    }

    /// A seven-field usage row or a two-field reference to the acknowledged series.
    ///
    /// Keys would more than double the size of a long history (docs-ai 014.003).
    private enum Row: Encodable, Hashable {
        case value(String, UsageTotals)
        case copy(start: Int, count: Int)

        // A series is ordered, not keyed: hours can repeat and model display names can collide.
        // Omit unchanged series. Otherwise reuse runs from the old order, skipping deleted rows.
        static func changes(_ rows: [Row]?, from base: [Row]?) -> [Row]? {
            guard let rows, let base else { return rows }
            var start = 0
            while start < min(rows.count, base.count), rows[start] == base[start] { start += 1 }
            if start == rows.count && start == base.count { return nil }

            var result: [Row] = []
            if start > 0 { result.append(.copy(start: 0, count: start)) }
            if start == rows.count { return result }
            var positions: [Row: Int] = [:]
            for i in base.indices.dropFirst(start) { positions[base[i]] = i }
            for row in rows.dropFirst(start) {
                guard let index = positions.removeValue(forKey: row) else {
                    result.append(row)
                    continue
                }
                if case .copy(let offset, let count) = result.last, offset + count == index {
                    result[result.count - 1] = .copy(start: offset, count: count + 1)
                } else {
                    result.append(.copy(start: index, count: 1))
                }
            }
            return result
        }

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            switch self {
            case .copy(let start, let count):
                try row.encode(start)
                try row.encode(count)
            case .value(let label, let totals):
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
}
