//
//  QuotaProjectionTests.swift
//  Tidemark
//
//  Created by Claude Code on behalf of Samuel He on 2026/11/4.
//

import Foundation
import Testing

@testable import TidemarkData

struct QuotaProjectionTests {
    private let day: TimeInterval = 86400
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A weekly window that opened at `start`, observed `elapsed` seconds later.
    private func weekly(used: Double?, elapsed: TimeInterval, observedAge: TimeInterval = 0) -> (QuotaWindow, Date) {
        let observedAt = start.addingTimeInterval(elapsed)
        let window = QuotaWindow(
            id: QuotaWindow.sevenDayID, usedPercent: used, resetsAt: start.addingTimeInterval(7 * day),
            duration: 7 * day, observedAt: observedAt, source: .live)
        return (window, observedAt.addingTimeInterval(observedAge))
    }

    @Test func weeklyWarningsRoundSeparatelyButProjectFromActualUsage() throws {
        let elapsed = 7 * day * 0.504
        let (quiet, now) = weekly(used: 52.49, elapsed: elapsed)
        #expect(quiet.paceWarning(at: now) == nil)
        let (fast, _) = weekly(used: 52.5, elapsed: elapsed)
        let warning = try #require(fast.paceWarning(at: now))
        #expect(warning.pace == .fast)
        #expect(abs(warning.exhaustion.timeIntervalSince(start) - elapsed / 0.525) < 0.001)
        #expect(weekly(used: 69, elapsed: elapsed).0.paceWarning(at: now)?.pace == .fast)
        #expect(weekly(used: 70, elapsed: elapsed).0.paceWarning(at: now)?.pace == .rapid)
    }

    @Test func fiveHourBurstsWarnOnlyAtRapidPaceFromTheFirstHourOnward() throws {
        let observed = start.addingTimeInterval(3600)
        for id in ["five_hour", "five_hour_3p"] {
            func reading(_ used: Double, at date: Date) -> QuotaWindow {
                QuotaWindow(
                    id: id, usedPercent: used, resetsAt: start.addingTimeInterval(18_000),
                    duration: 18_000, observedAt: date, source: .live)
            }
            let early = observed.addingTimeInterval(-1)
            #expect(reading(80, at: early).paceWarning(at: early) == nil)
            #expect(reading(39, at: observed).paceWarning(at: observed) == nil)
            let warning = try #require(reading(40, at: observed).paceWarning(at: observed.addingTimeInterval(600)))
            #expect(warning.pace == .rapid)
            #expect(warning.exhaustion == start.addingTimeInterval(9000))
        }
    }

    @Test func longerWindowsHaveNoPaceWarning() {
        let observed = start.addingTimeInterval(day)
        let monthly = QuotaWindow(
            id: "30_day", usedPercent: 50, resetsAt: start.addingTimeInterval(30 * day),
            duration: 30 * day, observedAt: observed, source: .live)
        #expect(monthly.paceWarning(at: observed) == nil)
    }

    @Test func staysQuietWhenTheQuotaLastsUntilTheReset() {
        let (window, now) = weekly(used: 20, elapsed: 3 * day)
        #expect(window.paceWarning(at: now) == nil)
    }

    @Test func staysQuietWithoutEnoughHistoryOrUsage() {
        for (used, elapsed) in [(90.0, 600.0), (0.0, 3 * day), (100.0, 3 * day)] {
            let (window, now) = weekly(used: used, elapsed: elapsed)
            #expect(window.paceWarning(at: now) == nil)
        }
        let (unreported, now) = weekly(used: nil, elapsed: day)
        #expect(unreported.paceWarning(at: now) == nil)
    }

    @Test func staysQuietForUntrustworthyReadings() {
        let (window, observed) = weekly(used: 80, elapsed: day)
        #expect(window.paceWarning(at: observed.addingTimeInterval(1800)) == nil)
        #expect(window.paceWarning(at: start.addingTimeInterval(8 * day)) == nil)
        let (nearlyEmpty, now) = weekly(used: 99, elapsed: day, observedAge: 900)
        #expect(nearlyEmpty.paceWarning(at: now) == nil)
    }

    @Test func onlyWeeklyWindowsAreWeekly() {
        let five = QuotaWindow(
            id: QuotaWindow.fiveHourID, usedPercent: 1, resetsAt: nil, duration: nil, observedAt: start, source: .live)
        let opus = QuotaWindow(
            id: "seven_day_opus", usedPercent: 1, resetsAt: nil, duration: nil, observedAt: start, source: .live)
        #expect(!five.isWeekly)
        #expect(opus.isWeekly)
        #expect(weekly(used: 1, elapsed: day).0.isWeekly)
    }
}
