//
//  WebPublisherTests.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation
import Testing

@testable import TidemarkData

struct WebPublisherTests {
    @Test func acceptsOnlyAnHTTPSOrigin() {
        #expect(DashboardOrigin(" HTTPS://Usage.Example:443/ ")?.url.absoluteString == "https://usage.example")
        #expect(DashboardOrigin("https://localhost:8443")?.url.port == 8443)
        for address in [
            "", "http://usage.example", "https://", "https://user:key@usage.example", "https://usage.example:0",
            "https://usage.example:65536", "https://usage.example/path", "https://usage.example?key=secret",
            "https://usage.example/#key", "https://usage.example%2fother"
        ] {
            #expect(DashboardOrigin(address) == nil)
        }
    }

    @Test func uploadIncludesOnlyVisiblePlansAndNoPrivateLabels() async throws {
        let fixture = try Fixture()
        let now = UsageHistoryTests.now
        let publisher = WebPublisher(environment: environment(fixture, now: now))
        let origin = try #require(DashboardOrigin("https://usage.example:8443"))
        let window = QuotaWindow(
            id: "seven_day_sonnet", usedPercent: 28, resetsAt: now + 518_400, duration: 604_800,
            observedAt: now - 90, source: .live)
        let unknown = QuotaWindow(
            id: "private-label", usedPercent: 1, resetsAt: nil, duration: nil, observedAt: now, source: .rollout)
        func account(_ id: String, _ tier: String) -> AccountUsage {
            AccountUsage(
                id: id, service: .claude, email: "private@example.com", plan: tier, isActive: true,
                windows: [window, unknown], issue: nil)
        }
        let services = [
            ServiceUsage(
                service: .claude,
                accounts: [account("first", "private-tier"), account("other", "team"), account("last", "pro")])
        ]
        var display = QuotaDisplayPreferences()
        display.accountOrder = ["other", "last", "first"]
        display.setVisible(false, accountID: "other")
        display.summaryChoices[.claude] = .off
        try await publisher.saveKey("server-key", for: origin)
        fixture.transport.respond = { _ in (204, Data()) }
        let result = await publisher.upload(to: origin, services: services, preferences: display)
        #expect(try result.get() == now)
        let request = try #require(fixture.transport.requests.first)
        #expect(request.url?.absoluteString == "https://usage.example:8443/v1/snapshot")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer server-key")
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        // Missing history is not zero usage. Only explicitly safe fields can cross the network.
        #expect(Set(json.keys) == ["capturedAt", "intervalSeconds", "plans", "version"])
        #expect(json["intervalSeconds"] as? Int == 300)
        let plans = try #require(json["plans"] as? [[String: Any]])
        #expect(plans.compactMap { $0["number"] as? Int } == [1, 2])
        let first = try #require(plans.first)
        #expect(first["tier"] as? String == "pro")
        #expect(Set(first.keys) == ["service", "number", "tier", "windows"])
        #expect(plans.last?["tier"] == nil)
        let windows = try #require(first["windows"] as? [[String: Any]])
        #expect(windows.compactMap { $0["kind"] as? String } == ["seven_day_sonnet"])
        let quota = try #require(windows.first)
        #expect(Set(quota.keys) == ["kind", "observedAt", "usedPercent", "resetsAt", "durationSeconds", "forecast"])
        #expect(quota["observedAt"] as? String == "2026-11-03T11:58:30Z")
        #expect(quota["usedPercent"] as? Int == 28)
        #expect(quota["resetsAt"] as? String == "2026-11-09T12:00:00Z")
        #expect((quota["forecast"] as? [String: Any])?["pace"] as? String == "fast")
    }

    @Test func aDifferentOriginCannotUseTheSavedUploadKey() async throws {
        let fixture = try Fixture()
        let publisher = WebPublisher(environment: environment(fixture, now: UsageHistoryTests.now))
        let origin = try #require(DashboardOrigin("https://usage.example"))
        let other = try #require(DashboardOrigin("https://usage.example:444"))
        try await publisher.saveKey("server-key", for: origin)
        let blocked = await publisher.upload(to: other, services: [], preferences: .init())
        #expect(blocked == .failure(.keychain))
        #expect(fixture.transport.requests.isEmpty)
        fixture.transport.respond = { _ in (401, Data()) }
        let rejected = await publisher.upload(to: origin, services: [], preferences: .init())
        #expect(rejected == .failure(.unauthorized))
    }

    private func environment(_ fixture: Fixture, now: Date) -> UsageEnvironment {
        UsageEnvironment(
            home: fixture.home, codexHome: fixture.home, ccSwitchHome: fixture.home,
            supportDirectory: fixture.home, credentials: fixture.credentials, transport: fixture.transport,
            claudeUsage: fixture.claudeUsage, agyUsage: fixture.agyUsage, now: { now })
    }
}
