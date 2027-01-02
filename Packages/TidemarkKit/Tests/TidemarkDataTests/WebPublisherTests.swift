//
//  WebPublisherTests.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2027/1/2.
//

import Foundation
import Testing
import zlib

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
        let env = environment(fixture, now: now)
        let publisher = WebPublisher(environment: env, historyReader: UsageHistoryReader(environment: env))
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
        let json = try payload(request)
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

    @Test func patchesOnlyAcknowledgedHistoryAndResendsFullCaptureOnMismatch() async throws {
        let fixture = try Fixture()
        let clock = Clock(UsageHistoryTests.now)
        var env = environment(fixture, now: clock.now)
        env.now = { clock.now }
        try UsageHistoryTests().makeDatabase(
            fixture, rollups: ["('2026-10-10', 'claude', 'p', 'm', '', 2, 100, 10, 0, 0, '1.5')"],
            logs: ["('a', 'codex', 'gpt', 20, 0, 0, 0, '1', 200, 'proxy', \(Int(clock.now.timeIntervalSince1970)))"])
        let publisher = WebPublisher(environment: env, historyReader: UsageHistoryReader(environment: env))
        let origin = try #require(DashboardOrigin("https://usage.example"))
        try await publisher.saveKey("server-key", for: origin)
        func upload() async -> Result<Date, WebUploadIssue> {
            clock.now += 300
            return await publisher.upload(
                to: origin, services: [], preferences: .init(), calendar: UsageHistoryTests.calendar)
        }

        fixture.transport.responseHeaders = ["ETag": "\"first\""]
        fixture.transport.respond = { _ in (204, Data()) }
        _ = try await upload().get()
        fixture.transport.respond = { _ in (409, Data()) }
        let conflict = await upload()
        #expect(conflict == .failure(.rejected))
        fixture.transport.responseHeaders = ["ETag": "\"resynced\""]
        fixture.transport.respond = { ($0.httpMethod == "PATCH" ? 412 : 204, Data()) }
        _ = try await upload().get()
        fixture.transport.respond = { _ in (204, Data()) }
        _ = try await upload().get()

        let requests = fixture.transport.requests
        try #require(requests.map(\.httpMethod) == ["PUT", "PATCH", "PATCH", "PUT", "PATCH"])
        #expect(
            requests.map { $0.value(forHTTPHeaderField: "If-Match") } == [
                nil, "\"first\"", "\"first\"", nil, "\"resynced\""
            ])
        let patch = try payload(requests[2])
        let full = try payload(requests[3])
        #expect(patch["capturedAt"] as? String == full["capturedAt"] as? String)
        let changes = try #require(patch["history"] as? [String: Any])
        #expect((changes["ranges"] as? [String: Any])?.isEmpty == true)
        let history = try #require(full["history"] as? [String: Any])
        #expect((history["ranges"] as? [String: Any])?.count == 6)

        let other = try #require(DashboardOrigin("https://other.example"))
        try await publisher.saveKey("other-key", for: other)
        _ = try await publisher.upload(to: other, services: [], preferences: .init()).get()
        #expect(fixture.transport.requests.last?.httpMethod == "PUT")
        #expect(fixture.transport.requests.last?.value(forHTTPHeaderField: "If-Match") == nil)
    }

    @Test func correctedRowsAndReorderedDuplicateNamesKeepTheirPositions() throws {
        let now = UsageHistoryTests.now
        func snapshot(_ values: [Int]) -> WebSnapshot {
            let groups = values.map {
                UsageGroup(key: "model-\($0)", totals: UsageTotals(inputTokens: $0), displayName: "Same")
            }
            let interval = DateInterval(start: now - 3600, end: now)
            let history = UsageHistory(
                range: .all, interval: interval, apps: [], models: groups, buckets: [], days: [], latestRecordAt: now)
            return WebSnapshot(
                capturedAt: now, services: [], preferences: .init(), history: [history],
                calendar: UsageHistoryTests.calendar)
        }
        let patch = snapshot([2, 3, 8]).delta(from: snapshot([1, 2, 3, 4]))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: Any]
        let history = try #require(json?["history"] as? [String: Any])
        let ranges = try #require(history["ranges"] as? [String: [String: [[Any]]]])
        let models = try #require(ranges["all"]?["models"])
        #expect(models as NSArray == [[1, 2], ["Same", 0, 0, 8, 0, 0, 0]] as NSArray)
    }

    private func payload(_ request: URLRequest) throws -> [String: Any] {
        #expect(request.value(forHTTPHeaderField: "Content-Encoding") == "gzip")
        let body = try #require(request.httpBody)
        var stream = z_stream()
        try #require(inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK)
        defer { inflateEnd(&stream) }
        var data = Data(count: 64 * 1024)
        let result = body.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            data.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(output.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        try #require(result == Z_STREAM_END)
        data.count = Int(stream.total_out)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func aDifferentOriginCannotUseTheSavedUploadKey() async throws {
        let fixture = try Fixture()
        let env = environment(fixture, now: UsageHistoryTests.now)
        let publisher = WebPublisher(environment: env, historyReader: UsageHistoryReader(environment: env))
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
            home: fixture.home, codexHome: fixture.home, ccSwitchHome: fixture.home.appending(path: ".cc-switch"),
            supportDirectory: fixture.home, credentials: fixture.credentials, transport: fixture.transport,
            claudeUsage: fixture.claudeUsage, agyUsage: fixture.agyUsage, now: { now })
    }
}
