import Foundation
import os
import QuotaCore
import RitmoClient
import RitmoUI
import Testing
@testable import RitmoMac

private let instant = Date(timeIntervalSince1970: 1_800_000_000)
private let first = "https://first.invalid:8446"
private let second = "https://second.invalid"

private func payload(count: Int = 5, pending: Bool = false, remaining: Int = 50, alias: String = "A",
                     reset: TimeInterval = 180_000, reversed: Bool = false, interval: Int = 420,
                     creditExpiration: TimeInterval? = nil) -> Data {
    let credits = creditExpiration.map {
        #","resetCredits":{"availableCount":1,"expirations":["\#(instant.addingTimeInterval($0).ISO8601Format())"]}"#
    } ?? ""
    let accounts = (0..<count).map { index in
        let date = pending && index == count - 1 ? "null" : "\"\(instant.ISO8601Format())\""
        return """
        {"id":"test-\(index)","provider":"codex","alias":"\(alias)\(index)","status":"ok","checkedAt":\(date),
         "windows":[{"key":"weekly","durationMinutes":10080,"usedPercent":\(100 - remaining),
                     "remainingPercent":\(remaining),"resetsAt":"\(instant.addingTimeInterval(reset).ISO8601Format())"\(credits)}]}
        """
    }
    let ordered = reversed ? Array(accounts.reversed()) : accounts
    return Data("""
    {"version":1,"intervalSeconds":\(interval),"generatedAt":"\(instant.ISO8601Format())","accounts":[\(ordered.joined(separator: ","))]}
    """.utf8)
}

private actor Transport: RitmoTransport {
    private var response: Result<Data, RitmoClientError> = .success(payload())
    private var block = false
    private var pending: CheckedContinuation<Void, Never>?
    private(set) var calls = 0

    func set(_ response: Result<Data, RitmoClientError>, blocked: Bool = false) {
        self.response = response
        block = blocked
    }

    func fetch(from origin: ServerOrigin) async throws -> Data {
        calls += 1
        let result = response
        if block {
            block = false
            await withCheckedContinuation { pending = $0 }
        }
        return try result.get()
    }

    func waitUntilBlocked() async {
        while pending == nil { await Task.yield() }
    }

    func release() {
        pending?.resume()
        pending = nil
    }
}

@MainActor private final class Services: WidgetReloader, LoginItemControlling {
    var status = LoginStatus.disabled
    var reloads = 0
    var opened: URL?

    func setEnabled(_ enabled: Bool) async throws {
        status = enabled ? .requiresApproval : .disabled
    }

    func reload() { reloads += 1 }
}

@MainActor private final class Harness {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let time = OSAllocatedUnfairLock(initialState: instant)
    let services = Services()
    let transport = Transport()
    let store: SharedQuotaStore
    let engine: RitmoClientEngine
    let model: RitmoAppModel
    var panel: PanelState { model.panel }
    var rows: [QuotaRow] { model.snapshot.groups.flatMap(\.rows) }

    init() throws {
        store = try SharedContainer(directory: directory).quotaStore()
        let clock: @Sendable () -> Date = { [time] in time.withLock { $0 } }
        engine = RitmoClientEngine(store: store, transport: transport, clock: clock)
        model = RitmoAppModel(engine: engine, store: store, clock: clock, login: services,
                              widgets: services, openURL: { [services] in services.opened = $0 })
    }

    func advance(_ seconds: TimeInterval) {
        time.withLock { $0.addTimeInterval(seconds) }
    }

    func configure(_ data: Data = payload()) async {
        await model.start()
        await transport.set(.success(data))
        panel.candidate = first
        await model.perform(.testCandidate)
        await model.perform(.save)
    }

    func refresh(_ response: Result<Data, RitmoClientError>) async {
        await transport.set(response)
        model.refresh(force: true)
        await model.request?.value
    }

    func clean() {
        model.closePanel()
        try? FileManager.default.removeItem(at: directory)
    }
}

@Test @MainActor func cacheIsVisibleWhileStartupRequestIsBlocked() async throws {
    let h = try Harness()
    defer { h.clean() }
    try await h.engine.configureServer(ServerOrigin(first))
    await h.transport.set(.success(payload(count: 6)), blocked: true)
    await h.model.start()
    await h.transport.waitUntilBlocked()
    await h.model.openPanel()
    #expect(h.rows.count == 5 && h.panel.refreshing)
    #expect(await h.transport.calls == 2)
    await h.transport.release()
    await h.model.request?.value
    #expect(h.rows.count == 6)
    #expect(h.services.reloads == 1)
}

@Test @MainActor func onboardingTestsBeforeSavingAndShowsForecasts() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.model.start()
    #expect(h.panel.connection == .unconfigured)
    #expect(!h.panel.loginEnabled && !h.panel.showAliases && !h.panel.compact)
    h.panel.candidate = first + "/path"
    await h.model.perform(.testCandidate)
    #expect(h.panel.connectionError?.contains("HTTPS") == true)
    #expect(await h.transport.calls == 0)
    h.panel.candidate = first
    await h.transport.set(.success(payload(pending: true)))
    await h.model.perform(.testCandidate)
    #expect(h.panel.validation == "5 cuentas · 1 esperando primera lectura")
    #expect(try h.store.settings().origin == nil)
    #expect(h.rows.isEmpty)
    await h.model.perform(.login(true))
    #expect(h.panel.loginMessage?.contains("Autoriza") == true)
    await h.model.perform(.login(false))
    #expect(!h.panel.loginEnabled && h.panel.loginMessage == nil)
    await h.model.perform(.save)
    #expect(h.panel.connection == .server(first))
    #expect(h.rows.compactMap(\.forecast).count == 4)
    #expect(await h.transport.calls == 1)
    await h.model.perform(.openWeb)
    #expect(h.services.opened == URL(string: first))
    await h.refresh(.success(payload()))
    #expect(h.rows.compactMap(\.forecast).count == 5)
    for count in [6, 20] {
        await h.refresh(.success(payload(count: count, reversed: true)))
        #expect(h.rows.map(\.reading.alias) == (0..<count).reversed().map { "A\($0)" })
    }
}

@Test @MainActor func demoIsExplicitPersistentAndOffline() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.model.start()
    await h.model.perform(.demo)
    await h.model.openPanel()
    h.model.refresh(force: true)
    await h.model.wake()
    await h.model.perform(.openWeb)
    #expect(h.services.opened == nil)
    #expect(await h.transport.calls == 0)
    #expect(h.panel.connection == .demo && h.rows.count == 7)
    #expect(h.model.nextPoll == nil && h.model.nextLocalUpdate == nil)
    #expect(try h.store.settings().mode == .demo)
    #expect(h.services.reloads == 1)
    h.panel.candidate = first
    await h.model.perform(.testCandidate)
    await h.model.perform(.save)
    #expect(h.rows.count == 5 && h.panel.connection == .server(first))
    await h.model.perform(.demo)
    #expect(try h.store.load(now: instant).cache == nil)
    #expect(h.panel.connection == .demo && h.rows.count == 7)
}

@Test @MainActor func serverChangeInvalidatesDelayedResultAndUnlinkErasesCache() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    let tokens = h.rows.map(\.reading.token)
    h.panel.candidate = second
    for error in [RitmoClientError.accessDenied, .network, .redirectBlocked] {
        await h.transport.set(.failure(error))
        await h.model.perform(.testCandidate)
        await h.model.perform(.save)
        #expect(h.panel.connectionError != nil && h.panel.validation == nil)
        #expect(h.panel.connection == .server(first))
        #expect(h.rows.map(\.reading.token) == tokens)
        #expect(h.services.reloads == 1)
    }
    await h.transport.set(.failure(.accessDenied), blocked: true)
    h.model.refresh()
    let late = h.model.request
    await h.transport.waitUntilBlocked()
    await h.transport.set(.success(payload(count: 1)))
    await h.model.perform(.testCandidate)
    await h.model.perform(.save)
    await h.transport.release()
    await late?.value
    #expect(h.panel.connection == .server(second))
    #expect(h.rows.count == 1 && !tokens.contains(h.rows[0].reading.token))
    #expect(h.services.reloads == 2)
    await h.model.perform(.unlink)
    #expect(h.panel.connection == .unconfigured && h.rows.isEmpty)
    #expect(try h.store.load(now: instant).cache == nil)
    #expect(h.services.reloads == 3)
}

@Test @MainActor func denialFromEitherProcessRevokesAndRequiresRetest() async throws {
    for fromWidget in [false, true] {
        let h = try Harness()
        defer { h.clean() }
        await h.configure()
        h.panel.show(row: h.rows[0].id)
        if fromWidget {
            let other = try SharedContainer(directory: h.directory).quotaStore()
            let generation = try other.settings().generation
            try other.applyRevocation(forOrigin: ServerOrigin(first), generation: generation)
            for _ in 0..<100 where h.panel.warning != .denied {
                try await Task.sleep(for: .milliseconds(10))
            }
        } else {
            await h.refresh(.failure(.accessDenied))
        }
        #expect(h.panel.warning == .denied && h.panel.warning?.message.contains("Tailscale") == true)
        #expect(h.rows.isEmpty && h.panel.expanded == nil)
        #expect(try h.store.load(now: instant).cache == nil)
        #expect(h.model.nextPoll == nil)
        await h.model.wake()
        await h.model.openPanel()
        #expect(h.services.reloads == 2)
        await h.transport.set(.success(payload()))
        await h.model.perform(.testCurrent)
        await h.model.request?.value
        #expect(h.rows.count == 5 && h.panel.warning == nil)
        #expect(h.services.reloads == 3)
    }
}

@Test @MainActor func historicalCopyBackoffAndContractWarnings() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    await h.refresh(.failure(.serverError(503)))
    #expect(h.model.snapshot.receivedAt == instant)
    #expect(h.panel.warning == .offline && h.panel.warning?.retryTitle == "Reintentar")
    #expect(h.rows.allSatisfy { $0.historicalRemaining == 0.5 && $0.forecast == nil && $0.summary == nil })
    for delay: Double in [30, 60, 120, 240, 480, 900, 900] {
        let now = h.time.withLock { $0 }
        #expect(h.model.nextPoll == now.addingTimeInterval(delay))
        h.advance(delay)
        await h.model.tick()
        await h.model.request?.value
    }
    for error in [RitmoClientError.invalidPayload, .incompatibleVersion(2)] {
        await h.refresh(.failure(error))
        #expect(h.panel.warning == (error == .invalidPayload ? .invalid : .incompatible))
        #expect(h.model.snapshot.receivedAt == instant)
        let calls = await h.transport.calls
        h.advance(60)
        await h.model.openPanel()
        await h.model.tick()
        #expect(await h.transport.calls == calls)
    }
}

@Test @MainActor func pollingAndWidgetReloadsAreIndependent() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    #expect(h.model.nextPoll == instant.addingTimeInterval(420))
    h.advance(59)
    await h.model.openPanel()
    #expect(await h.transport.calls == 1)
    #expect(h.model.nextPoll == instant.addingTimeInterval(60))
    h.model.closePanel()
    h.advance(1)
    await h.model.openPanel()
    await h.model.request?.value
    #expect(await h.transport.calls == 2)
    h.advance(60)
    await h.model.tick()
    await h.model.request?.value
    #expect(await h.transport.calls == 3)
    h.model.closePanel()
    h.advance(60)
    await h.model.tick()
    #expect(await h.transport.calls == 3)
    await h.model.wake()
    await h.model.request?.value
    #expect(await h.transport.calls == 4)
    await h.model.perform(.compact(true))
    #expect(h.services.reloads == 1)
    await h.model.perform(.aliases(true))
    #expect(h.services.reloads == 2)
    await h.refresh(.success(payload(remaining: 40)))
    #expect(h.services.reloads == 3)
    await h.refresh(.success(payload(remaining: 40, alias: "B")))
    #expect(h.services.reloads == 4)
    await h.refresh(.success(payload(remaining: 40, alias: "B", reversed: true)))
    #expect(h.services.reloads == 5)
    await h.refresh(.success(payload(remaining: 40, alias: "B", reset: 192, reversed: true)))
    #expect(h.model.nextLocalUpdate == instant.addingTimeInterval(192))
    #expect(h.services.reloads == 6)
    h.advance(12)
    await h.model.tick()
    #expect(h.rows.allSatisfy { $0.availability == .awaitingReset })
    await h.model.tick()
    #expect(h.services.reloads == 7)
}

@Test @MainActor func bankedChangesAndLocalExpirationReloadWidgetsWithoutPolling() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure(payload(count: 1))
    let initial = h.services.reloads
    await h.refresh(.success(payload(count: 1, creditExpiration: 45)))
    #expect(h.services.reloads == initial + 1)
    #expect(h.model.nextLocalUpdate == instant.addingTimeInterval(45))
    await h.refresh(.success(payload(count: 1, creditExpiration: 30)))
    #expect(h.services.reloads == initial + 2)
    #expect(h.model.nextLocalUpdate == instant.addingTimeInterval(30))
    let calls = await h.transport.calls
    h.advance(29)
    await h.model.tick()
    #expect(h.rows.first?.bankedResets?.availableCount == 1)
    #expect(h.services.reloads == initial + 2)
    h.advance(1)
    await h.model.tick()
    #expect(h.rows.first?.bankedResets == nil && h.rows.first?.summary?.percentage == "50%")
    #expect(h.services.reloads == initial + 3)
    #expect(h.model.nextLocalUpdate == instant.addingTimeInterval(90))
    #expect(await h.transport.calls == calls)
}

@Test @MainActor func anotherProcessCanRecoverAnOfflineCopy() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    await h.refresh(.failure(.timeout))
    await h.transport.set(.success(payload()), blocked: true)
    h.model.refresh(force: true)
    await h.transport.waitUntilBlocked()
    await h.model.openPanel()
    #expect(h.panel.warning == .offline)
    #expect(h.rows.allSatisfy { $0.forecast == nil })
    await h.transport.release()
    await h.model.request?.value
    #expect(h.panel.warning == nil)
    await h.refresh(.failure(.network))
    let previous = h.services.reloads
    h.advance(5)
    let other = try SharedContainer(directory: h.directory).quotaStore()
    let widget = RitmoClientEngine(store: other, transport: h.transport, clock: { instant.addingTimeInterval(5) })
    await h.transport.set(.success(payload(count: 6)))
    try await widget.refresh()
    for _ in 0..<100 where h.rows.count != 6 {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(h.panel.warning == nil && h.rows.count == 6)
    #expect(h.services.reloads == previous + 1)
}

@Test @MainActor func testHostAlwaysUsesIndependentLocalStores() async throws {
    let a = SharedContainer()
    let b = SharedContainer()
    #expect(!a.usesGroup && !b.usesGroup)
    let store = try a.quotaStore()
    try store.updatePreferences(menuBarCompact: true)
    #expect(try a.quotaStore().settings().menuBarCompact)
    #expect(try !b.quotaStore().settings().menuBarCompact)
}

@Test @MainActor func backgroundIntervalAndMissingCacheOnOpen() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    h.advance(419)
    await h.model.tick()
    #expect(await h.transport.calls == 1)
    h.advance(1)
    await h.model.tick()
    await h.model.request?.value
    #expect(await h.transport.calls == 2)
    try FileManager.default.removeItem(at: h.directory.appending(path: "Quotas/cache.json"))
    await h.transport.set(.failure(.serverError(503)))
    await h.model.openPanel()
    await h.model.request?.value
    #expect(await h.transport.calls == 3)
    #expect(h.panel.warning == .offline && h.rows.isEmpty && h.model.snapshot.receivedAt == nil)
    #expect(h.panel.warning?.retryTitle == "Reintentar")
    await h.model.openPanel()
    #expect(await h.transport.calls == 3)
}

@Test @MainActor func draftSurvivesPopoverAndActiveTestShowsPendingCount() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    h.panel.page = .connect
    h.panel.candidate = second
    await h.model.perform(.testCandidate)
    h.model.closePanel()
    await h.model.openPanel()
    #expect(h.panel.page == .connect && h.panel.candidate == second && h.panel.validation != nil)
    h.panel.showSettings()
    await h.transport.set(.success(payload(count: 6, pending: true)))
    await h.model.perform(.testCurrent)
    await h.model.request?.value
    #expect(h.panel.currentResult?.contains("6 cuentas · 1 esperando primera lectura") == true)
    await h.refresh(.failure(.accessDenied))
    #expect(h.panel.page == .settings && h.panel.warning == .denied)
    h.panel.show()
    await h.transport.set(.failure(.timeout))
    await h.model.perform(.testCurrent)
    await h.model.request?.value
    #expect(h.panel.currentResult?.contains("tiempo de espera") == true)
    #expect(h.rows.isEmpty && h.panel.warning == .denied)
    await h.transport.set(.success(payload(count: 1)))
    await h.model.perform(.testCurrent)
    await h.model.request?.value
    #expect(h.panel.currentResult?.contains("1 cuenta · 0 esperando") == true)
}

@Test @MainActor func storageFailureUsesRegularPollAndWidgetCanRetryHistoricalCopy() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    await h.refresh(.failure(.storage))
    #expect(h.panel.warning == .storage)
    #expect(h.services.reloads == 2)
    await h.refresh(.failure(.storage))
    #expect(h.services.reloads == 2)
    #expect(h.model.nextPoll == instant.addingTimeInterval(420))
    await h.refresh(.failure(.timeout))
    #expect(h.panel.warning == .offline)
    await h.transport.set(.success(payload()))
    await h.model.openPanel(fromWidget: true)
    await h.model.request?.value
    #expect(h.panel.warning == nil && h.rows.allSatisfy { $0.summary != nil })
}

@Test @MainActor func privateAliasAndClockTicksAvoidReloadWhileExpiryAndRecoveryReload() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    await h.refresh(.success(payload(alias: "B")))
    #expect(h.services.reloads == 1)
    h.advance(60)
    await h.model.synchronize()
    #expect(h.services.reloads == 1)
    h.advance(800)
    await h.model.synchronize()
    #expect(h.services.reloads == 2)
    await h.model.synchronize()
    #expect(h.services.reloads == 2)
    let data = String(decoding: payload(alias: "B"), as: UTF8.self)
        .replacingOccurrences(of: instant.ISO8601Format(), with: instant.addingTimeInterval(860).ISO8601Format())
    await h.refresh(.success(Data(data.utf8)))
    #expect(h.services.reloads == 3)
}

@Test @MainActor func closingAndUnlinkCancelRefreshWaiters() async throws {
    for unlink in [true, false] {
        let h = try Harness()
        defer { h.clean() }
        await h.configure()
        await h.transport.set(.success(payload()), blocked: true)
        h.model.refresh()
        await h.transport.waitUntilBlocked()
        let request = try #require(h.model.request)
        if unlink { await h.model.perform(.unlink) } else { h.model.closePanel() }
        #expect(request.isCancelled && !h.panel.refreshing)
        await h.transport.release()
        await request.value
        if unlink { #expect(h.rows.isEmpty && h.panel.connection == .unconfigured) }
    }
}

@Test @MainActor func identicalNewerSamplesDoNotSpendTimelineReloads() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    for seconds in [420.0, 840.0, 1_260.0, 1_680.0, 2_100.0] {
        h.advance(420)
        let data = String(decoding: payload(), as: UTF8.self)
            .replacingOccurrences(of: instant.ISO8601Format(), with: instant.addingTimeInterval(seconds).ISO8601Format())
        await h.refresh(.success(Data(data.utf8)))
        #expect(h.services.reloads == 1)
    }
    let changed = String(decoding: payload(remaining: 39, reset: 2_110), as: UTF8.self)
        .replacingOccurrences(of: instant.ISO8601Format(), with: instant.addingTimeInterval(2_100).ISO8601Format())
    await h.refresh(.success(Data(changed.utf8)))
    #expect(h.services.reloads == 2)
    await h.model.perform(.aliases(true))
    #expect(h.services.reloads == 3)
    h.advance(10)
    await h.model.tick()
    #expect(h.rows.allSatisfy { $0.availability == .awaitingReset })
    #expect(h.services.reloads == 4)
    await h.refresh(.failure(.accessDenied))
    #expect(h.panel.warning == .denied && h.services.reloads == 5)
}

@Test @MainActor func onlyTimingChangesAreCoalescedAndOfflineTransitionsAreImmediate() async throws {
    let h = try Harness()
    defer { h.clean() }
    await h.configure()
    await h.refresh(.success(payload(interval: 450)))
    h.advance(59)
    await h.refresh(.success(payload(interval: 480)))
    #expect(h.services.reloads == 1)
    h.advance(1)
    await h.model.tick()
    #expect(h.services.reloads == 2)
    await h.refresh(.failure(.network))
    #expect(h.services.reloads == 3)
    await h.refresh(.failure(.network))
    #expect(h.services.reloads == 3)
    await h.refresh(.success(payload(interval: 480)))
    #expect(h.services.reloads == 4)
    await h.refresh(.success(payload(interval: 500)))
    #expect(h.services.reloads == 4)
    await h.refresh(.failure(.accessDenied))
    #expect(h.services.reloads == 5 && h.rows.isEmpty)
}

@Test @MainActor func changedWeightsRefreshTheWidgetWithoutNewQuotaReadings() async throws {
    let h = try Harness()
    defer { h.clean() }
    func weightedPayload(_ weight: Int) -> Data {
        let json = String(decoding: payload(count: 2), as: UTF8.self)
            .replacingOccurrences(of: #""id":"test-0""#, with: #""id":"test-0","weight":1"#)
            .replacingOccurrences(of: #""id":"test-1""#, with: #""id":"test-1","weight":\#(weight)"#)
        return Data(json.utf8)
    }
    await h.configure(weightedPayload(1))
    let initial = h.services.reloads
    await h.refresh(.success(weightedPayload(5)))
    #expect(h.rows.map { $0.reading.weight } == [1, 5])
    #expect(h.services.reloads == initial + 1)
    await h.refresh(.success(weightedPayload(5)))
    #expect(h.services.reloads == initial + 1)
}
