import Foundation
import os
import QuotaCore
import RitmoClient
import RitmoUI
import Testing
import WidgetKit

private let now = DemoFixture.reference
private let origin = try! ServerOrigin("https://widget.invalid")
private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

private func payload(generated: Double = 0, checked: Double = 0, secondChecked: Double? = nil,
                     fableReset: Double = 90_000, partial: Bool = false, interval: Int = 300,
                     creditExpirations: [Double] = []) -> Data {
    func window(_ key: String, _ amount: Int, reset: Double = 95_000, expirations: [Double] = []) -> String {
        let dates = expirations.map { "\"\(at($0).ISO8601Format())\"" }.joined(separator: ",")
        let credits = expirations.isEmpty ? "" :
            #","resetCredits":{"availableCount":\#(expirations.count),"expirations":[\#(dates)]}"#
        return """
        {"key":"\(key)","durationMinutes":10080,"usedPercent":\(100-amount),"remainingPercent":\(amount),
         "resetsAt":"\(at(reset).ISO8601Format())"\(credits)}
        """
    }
    func account(_ index: Int, _ provider: String, _ sample: Double, _ windows: [String]) -> String {
        """
        {"id":"test-\(index)","provider":"\(provider)","alias":"Alias\(index)","status":"ok",
         "checkedAt":"\(at(sample).ISO8601Format())","windows":[\(windows.joined(separator: ","))]}
        """
    }
    let accounts = [
        account(1, "claude", checked, [window("weekly", 46), window("fable", 0, reset: fableReset)]),
        account(2, "claude", secondChecked ?? checked, [window("weekly", 80)] + (partial ? [] : [window("fable", 98)])),
        account(3, "codex", checked, [window("weekly", 20, expirations: creditExpirations)])
    ]
    return Data("""
    {"version":1,"intervalSeconds":\(interval),"generatedAt":"\(at(generated).ISO8601Format())",
     "accounts":[\(accounts.joined(separator: ","))]}
    """.utf8)
}

private actor WidgetTransport: RitmoTransport {
    var response: Result<Data, RitmoClientError> = .success(payload())
    private(set) var calls = 0
    private var latency = Duration.zero

    func set(_ response: Result<Data, RitmoClientError>, latency: Duration = .zero) {
        self.response = response
        self.latency = latency
    }

    func fetch(from origin: ServerOrigin) async throws -> Data {
        calls += 1
        if latency > .zero { try await Task.sleep(for: latency) }
        return try response.get()
    }
}

private struct Harness {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let transport = WidgetTransport()
    let store: SharedQuotaStore
    let time = OSAllocatedUnfairLock(initialState: now)
    let reloads = OSAllocatedUnfairLock(initialState: 0)

    let client: WidgetClient

    init() throws {
        let container = SharedContainer(directory: directory)
        store = try container.quotaStore()
        client = WidgetClient(container: container, transport: transport, clock: { [time] in time.withLock { $0 } })
    }

    var provider: RitmoTimelineProvider {
        RitmoTimelineProvider(client: client, reload: { reloads.withLock { $0 += 1 } })
    }

    var engine: RitmoClientEngine {
        RitmoClientEngine(store: store, transport: transport, clock: { time.withLock { $0 } })
    }

    func plan(_ data: Data, family: WidgetFamily = .systemMedium) async throws -> WidgetPlan {
        await transport.set(.success(data))
        try await engine.configureServer(origin)
        return await provider.plan(for: .all, family: family)
    }

    func clean() { try? FileManager.default.removeItem(at: directory) }
}

private extension WidgetPlan {
    func content(at seconds: Double) throws -> WidgetPresentation {
        try #require(entries.last { $0.date <= at(seconds) }?.content)
    }
}

@Test func demoUsesFixedClockAndInstanceFilterWithoutNetwork() async throws {
    let h = try Harness()
    defer { h.clean() }
    let initial = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(initial.entries[0].content == nil && initial.entries[0].message?.contains("Abre Ritmo") == true)
    try await h.engine.switchToDemo()
    let intent = RitmoWidgetIntent()
    #expect(intent.filter == .all)
    intent.filter = .claude
    let plan = await h.provider.plan(for: intent.filter, family: .systemLarge)
    #expect(plan.reload == nil && plan.entries.count == 1 && plan.entries[0].date == now)
    let demo = try plan.content(at: 0)
    #expect(demo.reference == "Demo · 09:30")
    #expect(demo.groups.map(\.id) == [.claudeWeekly, .claudeFable])
    #expect(demo.groups[1].rows.first?.name == "A")
    #expect(demo.url == Provider.claude.groupURL)
    let all = await h.provider.plan(for: .all, family: .systemLarge)
    let links = try all.content(at: 0).groups.flatMap(\.rows).map(\.url)
    #expect(Set(links).count == 7)
    #expect(links.allSatisfy { DemoFixture.snapshot.rowID(for: $0) != nil })
    #expect(await h.transport.calls == 0)
}

@Test func mediumFreezesCompleteMeansAtGenerationForMoreThanAnHour() async throws {
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(generated: -50, checked: -60))
    let live = try plan.content(at: 0)
    #expect(!live.historical && live.groups[1].exhausted)
    let frozen = try plan.content(at: 3_900)
    #expect(frozen.reference == "Resumen de las 09:29")
    #expect(frozen.groups.map { $0.average?.percentage } == ["63%", "49%", "20%"])
    #expect(frozen.groups.allSatisfy { $0.historical && !$0.exhausted && $0.difference == nil })
    #expect(frozen.groups[0].average?.ideal == 95_050.0 / 604_800)
    #expect(frozen.groups[0].average?.ideal != live.groups[0].average?.ideal)
    let partial = try await h.plan(payload(partial: true))
    #expect(try partial.content(at: 3_900).groups[1].average == nil)
    let stale = try await h.plan(payload(secondChecked: -601))
    #expect(try stale.content(at: 3_900).groups[0].average == nil)
}

@Test func resetRemovesOnlyFableAndItsMean() async throws {
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(fableReset: 4_200), family: .systemExtraLarge)
    let before = try plan.content(at: 4_199)
    #expect(before.groups[1].average?.percentage == "49%")
    for row in before.groups.flatMap(\.rows) {
        #expect(row.reset == nil && row.difference == nil && row.detail == "Lectura 09:30")
        #expect(!row.spoken.contains("Agotada") && !row.spoken.contains("renueva"))
    }
    let after = try plan.content(at: 4_200)
    let fable = after.groups[1]
    #expect(fable.average == nil && fable.missing == "Esperando renovación")
    #expect(fable.rows[0].summary == nil && fable.rows[0].detail == "Esperando renovación")
    #expect(fable.rows[1].summary?.percentage == "98%")
    #expect(after.groups[0].average?.percentage == "63%" && after.groups[2].average?.percentage == "20%")
}

@Test func timelineCoalescesConservativelyAndExpiresByAccount() async throws {
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(checked: -330, secondChecked: -20, fableReset: 650))
    #expect(await h.transport.calls == 2) // The server returned the same aging sample.
    #expect(plan.entries.map(\.date) == [now, at(580), at(86_070), at(86_380)])
    #expect(try plan.content(at: 0).historical)
    #expect(try plan.content(at: 580).groups[1].missing == "Esperando renovación")
    #expect(try plan.content(at: 86_070).groups[0].average == nil)
    #expect(plan.entries.last?.content == nil)
    for (a, b) in zip(plan.entries, plan.entries.dropFirst()) {
        #expect(b.date.timeIntervalSince(a.date) >= 300)
    }
    let normal = try await h.plan(payload())
    #expect(normal.entries.last?.date == at(86_400) && normal.entries.last?.content == nil)
    let future = try await h.plan(payload(checked: 100))
    #expect(future.entries.last?.date == at(86_400))
}

@Test func bankedExpirationsDriveLiveAndFrozenEntriesAndReload() async throws {
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(creditExpirations: [300, 900]), family: .systemLarge)
    #expect(plan.reload == at(900))
    #expect(plan.entries.map(\.date) == [now, at(300), at(600), at(900), at(86_400)])
    #expect(try plan.content(at: 299).groups[2].rows[0].bankedLabel == "+2 · 5m")
    #expect(try plan.content(at: 300).groups[2].rows[0].bankedLabel == "+1 · 10m")
    let frozen = try plan.content(at: 899).groups[2].rows[0]
    #expect(frozen.historical && frozen.bankedLabel == "+1" && !frozen.bankedUrgent)
    #expect(!frozen.spoken.lowercased().contains("caduca en"))
    let expired = try plan.content(at: 900).groups[2]
    #expect(!expired.hasBankedResets && expired.rows[0].bankedLabel == nil)
    #expect(!expired.rows[0].spoken.contains("guardado") && expired.average?.percentage == "20%")
    let other = await h.provider.plan(for: .claude, family: .systemMedium)
    #expect(other.reload == at(1_200) && !other.entries.contains { $0.date == at(300) })
    #expect(await h.transport.calls == 1)
}

@Test func nearbyBankedExpirationsRespectMinimumEntrySpacing() async throws {
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(creditExpirations: [0, 299, 900, 905]), family: .systemMedium)
    #expect(plan.reload == at(900))
    #expect(plan.entries.map(\.date) == [now, at(600), at(900), at(86_400)])
    #expect(try plan.content(at: 0).groups[2].hasBankedResets)
    #expect(try !plan.content(at: 900).groups[2].hasBankedResets)
}

@Test func reloadPolicyUsesResetsAndRetention() async throws {
    for (reset, expected) in [(300.0, 1_200.0), (301, 301), (780, 780), (2_000, 1_200)] {
        let h = try Harness()
        defer { h.clean() }
        let plan = try await h.plan(payload(fableReset: reset))
        #expect(plan.reload == at(expected))
        #expect(await h.transport.calls == 1)
    }
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(checked: -85_900))
    #expect(plan.reload == at(500))
}

@Test func closedAppRefreshAndRevocation() async throws {
    let h = try Harness()
    defer { h.clean() }
    let fresh = try await h.plan(payload(), family: .systemLarge)
    #expect(await h.transport.calls == 1) // Only the initial connection test.
    let rows = try fresh.content(at: 0).groups.flatMap(\.rows)
    #expect(rows.allSatisfy { !$0.spoken.contains("Alias") && $0.name == String($0.id) })
    try h.store.updatePreferences(showAliasesInWidgets: true)
    let aliases = await h.provider.plan(for: .claude, family: .systemLarge)
    #expect(try aliases.content(at: 0).groups[1].rows[0].name == "Alias1")
    h.time.withLock { $0 = at(700) }
    await h.transport.set(.success(payload(generated: 700, checked: 700)))
    let refreshed = await h.provider.plan(for: .all, family: .systemLarge)
    #expect(try !refreshed.content(at: 700).historical)
    #expect(try h.store.load(now: at(700)).cache?.snapshot.generatedAt == at(700))
    #expect(await h.transport.calls == 2)
    h.time.withLock { $0 = at(1_500) }
    for (seconds, error) in [(1_500.0, RitmoClientError.network), (1_530, .timeout), (1_590, .serverError(503))] {
        h.time.withLock { $0 = at(seconds) }
        await h.transport.set(.failure(error))
        let offline = await h.provider.plan(for: .all, family: .systemLarge)
        #expect(try offline.content(at: seconds).reference == "Resumen de las 09:41")
        #expect(try offline.content(at: seconds).groups[0].average?.percentage == "63%")
    }
    h.time.withLock { $0 = at(1_710) }
    await h.transport.set(.failure(.accessDenied))
    let denied = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(denied.entries[0].content == nil && denied.entries[0].message == PanelWarning.denied.message)
    #expect(h.reloads.withLock { $0 } == 1)
    #expect(try h.store.load(now: at(1_710)).cache == nil)
    #expect(try h.store.settings().accessState == .revoked)
    _ = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(await h.transport.calls == 6)
}

@Test func invalidContractForcesNetworkAndSnapshotStaysLocal() async throws {
    let h = try Harness()
    defer { h.clean() }
    _ = try await h.plan(payload())
    await h.transport.set(.failure(.invalidPayload))
    await #expect(throws: RitmoClientError.invalidPayload) { try await h.engine.refresh() }
    let snapshot = await h.provider.plan(for: .codex, family: .systemMedium, allowNetwork: false)
    #expect(try snapshot.content(at: 0).historical)
    #expect(try snapshot.content(at: 0).warning == ContractWarning.invalidPayload.label)
    #expect(await h.transport.calls == 2)
    await h.transport.set(.success(payload()))
    let recovered = await h.provider.plan(for: .codex, family: .systemMedium)
    #expect(try !recovered.content(at: 0).historical)
    #expect(try h.store.settings().contractWarning == nil)
    #expect(await h.transport.calls == 3)
}

@Test func nearResetIsRemovedImmediatelyAndExpiredFallbackContainsNoData() async throws {
    let h = try Harness()
    defer { h.clean() }
    let plan = try await h.plan(payload(fableReset: 299), family: .systemLarge)
    #expect(await h.transport.calls == 2)
    let first = try plan.content(at: 0)
    #expect(first.groups[0].average != nil && first.groups[1].average == nil)
    #expect(first.groups[1].rows.first?.detail == "Esperando renovación")
    #expect(first.groups[0].rows.first?.summary?.ideal == 95_000.0 / 604_800)
    h.time.withLock { $0 = at(86_400) }
    await h.transport.set(.failure(.network))
    let expired = await h.provider.plan(for: .all, family: .systemLarge)
    #expect(expired.entries.count == 1 && expired.entries.first?.content == nil)
}

@Test func refreshesBeforeFirstEntryWouldFreeze() async throws {
    for age in [300.0, 301, 450, 600] {
        let h = try Harness()
        defer { h.clean() }
        await h.transport.set(.success(payload(generated: -age, checked: -age)))
        try await h.engine.configureServer(origin)
        #expect(await h.transport.calls == 1)
        await h.transport.set(.success(payload()))
        let plan = await h.provider.plan(for: .all, family: .systemMedium)
        #expect(await h.transport.calls == (age == 300 ? 1 : 2))
        #expect(try !plan.content(at: 0).historical)
        #expect(try plan.content(at: 0).groups[0].average?.percentage == "63%")
    }
}

@Test func pendingAndUnavailableAccountsRespectServerFreshness() async throws {
    let h = try Harness()
    defer { h.clean() }
    let data = Data("""
    {"version":1,"intervalSeconds":300,"generatedAt":"\(now.ISO8601Format())","accounts":[
      {"id":"a","provider":"codex","alias":"A","status":"ok","checkedAt":null,"windows":[]},
      {"id":"b","provider":"codex","alias":"B","status":"unavailable",
       "checkedAt":"\(at(-900).ISO8601Format())","windows":[]}]}
    """.utf8)
    _ = try await h.plan(data)
    h.time.withLock { $0 = at(300) }
    _ = await h.provider.plan(for: .codex, family: .systemLarge)
    #expect(await h.transport.calls == 1)
    h.time.withLock { $0 = at(301) }
    _ = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(await h.transport.calls == 2)
}

@Test func simultaneousTimelinesShareRequestAndBackoff() async throws {
    let h = try Harness()
    defer { h.clean() }
    _ = try await h.plan(payload())
    h.time.withLock { $0 = at(450) }
    await h.transport.set(.success(payload(generated: 450, checked: 450)), latency: .milliseconds(100))
    async let medium = h.provider.plan(for: .all, family: .systemMedium)
    async let large = h.provider.plan(for: .claude, family: .systemLarge)
    let plans = await [medium, large]
    #expect(await h.transport.calls == 2) // Configuration and one shared refresh.
    for plan in plans {
        #expect(try !plan.content(at: 450).historical)
    }
    h.time.withLock { $0 = at(900) }
    await h.transport.set(.failure(.network))
    _ = await h.provider.plan(for: .all, family: .systemLarge)
    let retry = await h.provider.plan(for: .codex, family: .systemMedium)
    #expect(try retry.content(at: 900).historical)
    #expect(await h.transport.calls == 3)
}

@Test func retentionLimitsLongPollingIntervals() async throws {
    let h = try Harness()
    defer { h.clean() }
    _ = try await h.plan(payload(checked: -86_100, interval: 86_400))
    #expect(await h.transport.calls == 1)
    h.time.withLock { $0 = at(1) }
    await h.transport.set(.success(payload(generated: 1, checked: 1)))
    let plan = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(await h.transport.calls == 2)
    #expect(try !plan.content(at: 1).historical)
}

@Test func privacyReplanPreservesFailureOnlyForTheSameCache() async throws {
    let h = try Harness()
    defer { h.clean() }
    _ = try await h.plan(payload())
    try h.store.updatePreferences(showAliasesInWidgets: true)
    let previous = try h.store.load(now: now)
    let planner = WidgetTimelinePlanner(family: .systemLarge, provider: .codex)
    try h.store.updatePreferences(showAliasesInWidgets: false)
    let result = try h.provider.verifiedPlan(planner, store: h.store, state: previous, failedCache: previous.cache)
    let frozen = try result.content(at: 0)
    #expect(frozen.historical && frozen.reference == "Resumen de las 09:30")
    let row = try #require(frozen.groups.first?.rows.first)
    #expect(row.name == "1" && !row.spoken.contains("Alias"))
    h.time.withLock { $0 = at(1) }
    await h.transport.set(.success(payload(generated: 1, checked: 1)))
    try await h.engine.refresh()
    let fresh = try h.provider.verifiedPlan(planner, store: h.store, state: previous, failedCache: previous.cache)
    #expect(try !fresh.content(at: 1).historical)
}

@Test func serverMarkedStaleUsesGenerationUntilNextEntryWouldExpire() async throws {
    let h = try Harness()
    defer { h.clean() }
    let data = Data("""
    {"version":1,"intervalSeconds":300,"generatedAt":"\(now.ISO8601Format())","accounts":[
      {"id":"a","provider":"codex","alias":"A","status":"stale","checkedAt":"\(at(-900).ISO8601Format())",
       "windows":[{"key":"weekly","durationMinutes":10080,"usedPercent":80,"remainingPercent":20}]}]}
    """.utf8)
    let plan = try await h.plan(data)
    #expect(try plan.content(at: 0).groups[0].average == nil)
    h.time.withLock { $0 = at(300) }
    _ = await h.provider.plan(for: .codex, family: .systemMedium)
    #expect(await h.transport.calls == 1)
    h.time.withLock { $0 = at(301) }
    _ = await h.provider.plan(for: .codex, family: .systemMedium)
    #expect(await h.transport.calls == 2)
}

@Test func appWriteClearsWidgetBackoffBeforeNextRefresh() async throws {
    let h = try Harness()
    defer { h.clean() }
    _ = try await h.plan(payload())
    h.time.withLock { $0 = at(450) }
    await h.transport.set(.failure(.network))
    _ = await h.provider.plan(for: .all, family: .systemMedium)
    let (_, widget) = try await h.client.connect()
    #expect(try await widget.loadCachedState(now: at(450)).retryAfter == at(480))

    // The app saves a sample with just enough life left for the first entry.
    h.time.withLock { $0 = at(451) }
    await h.transport.set(.success(payload(generated: 451, checked: 151)))
    try await h.engine.refresh()
    let fresh = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(try !fresh.content(at: 451).historical)
    #expect(await h.transport.calls == 3)

    // One second later the widget must be able to refresh inside its old retry interval.
    h.time.withLock { $0 = at(452) }
    await h.transport.set(.success(payload(generated: 452, checked: 452)))
    let renewed = await h.provider.plan(for: .all, family: .systemMedium)
    #expect(await h.transport.calls == 4)
    #expect(try !renewed.content(at: 452).historical)
    #expect(try await widget.loadCachedState(now: at(452)).retryAfter == nil)
}
