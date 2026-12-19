import Foundation
import os
import QuotaCore
import Testing
@testable import RitmoClient

private actor Stub: RitmoTransport {
    var calls = 0
    private var result: Result<Data, RitmoClientError>
    private var gate: CheckedContinuation<Void, Never>?
    private var paused: Bool

    init(_ result: Result<Data, RitmoClientError> = .success(data()), paused: Bool = false) {
        self.result = result
        self.paused = paused
    }

    func respond(_ result: Result<Data, RitmoClientError>) { self.result = result }

    func fetch(from origin: ServerOrigin) async throws -> Data {
        calls += 1
        let response = result
        if paused {
            paused = false
            await withCheckedContinuation { gate = $0 }
        }
        return try response.get()
    }

    func waitForRequest() async {
        while gate == nil { await Task.yield() }
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}

@Test(arguments: [true, false])
func revocationWinsAcrossAppAndWidget(widgetDenies: Bool) async throws {
    let count = OSAllocatedUnfairLock(initialState: 0)
    let notify: @Sendable () -> Void = { count.withLock { $0 += 1 } }
    let box = try Sandbox(notify: notify)
    defer { try? box.clean() }
    try box.activate()
    let widgetStore = try SharedQuotaStore(directory: box.directory, notifier: notify)
    let late = Stub(paused: true)
    let rejection = Stub(.failure(.accessDenied))
    let app = RitmoClientEngine(store: box.store, transport: widgetDenies ? late : rejection, clock: { now })
    let widget = RitmoClientEngine(store: widgetStore, transport: widgetDenies ? rejection : late, clock: { now })
    let pending = widgetDenies ? app : widget
    let revoking = widgetDenies ? widget : app
    let token = try #require(box.cache().rowTokens.values.first)
    #expect(try await pending.resolveLinkToken(token) != nil)
    let request = Task { try await pending.refresh() }
    await late.waitForRequest()
    await #expect(throws: RitmoClientError.accessDenied) { try await revoking.refresh() }
    await late.release()
    await #expect(throws: RitmoClientError.superseded) { try await request.value }
    let state = try box.store.load(now: now)
    #expect(state.settings.accessState == .revoked && state.settings.generation == 2)
    #expect(state.cache == nil)
    #expect(!FileManager.default.fileExists(atPath: box.cacheFile.path))
    #expect(try await pending.resolveLinkToken(token) == nil)
    #expect(try await revoking.loadCachedEvaluation(now: now) == nil)
    #expect(try !widgetStore.applyRevocation(forOrigin: origin, generation: 1))
    #expect(count.withLock { $0 } == 2)
    await #expect(throws: RitmoClientError.accessDenied) { try await pending.refresh(force: true) }
    try await pending.configureServer(origin)
    #expect(try await pending.resolveLinkToken(token) == nil)
    #expect(try box.store.settings().generation == 3)
}

@Test(arguments: [true, false])
func earlierServerCannotReplaceOrRevokeNewOrigin(denied: Bool) async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let late = Stub(denied ? .failure(.accessDenied) : .success(data()), paused: true)
    let app = RitmoClientEngine(store: box.store, transport: late, clock: { now })
    let widget = RitmoClientEngine(store: box.store, transport: Stub(.success(data([account("b")]))), clock: { now })
    let request = Task { try await app.refresh() }
    await late.waitForRequest()
    try await widget.configureServer(candidate)
    await late.release()
    await #expect(throws: RitmoClientError.superseded) { try await request.value }
    let cache = try box.cache()
    #expect(cache.origin == candidate && cache.generation == 2)
    #expect(cache.snapshot.accounts.map(\.id) == ["b"])
}

@Test func candidateFailuresAndManualModeChanges() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let old = try box.cache()
    let stub = Stub()
    let engine = RitmoClientEngine(store: box.store, transport: stub, clock: { now })
    for failure in [RitmoClientError.accessDenied, .network, .timeout, .redirectBlocked, .serverError(500)] {
        await stub.respond(.failure(failure))
        await #expect(throws: failure) { try await engine.testConnection(to: candidate) }
        await #expect(throws: failure) { try await engine.configureServer(candidate) }
        #expect(try box.cache().rowTokens == old.rowTokens)
        #expect(try box.store.settings().matches(origin, 1))
    }
    await stub.respond(.success(Data()))
    await #expect(throws: RitmoClientError.invalidPayload) { try await engine.refresh() }
    #expect(try box.cache().rowTokens == old.rowTokens)
    try await engine.switchToDemo()
    #expect(try box.store.load(now: now).cache == nil)
    #expect(try await engine.refresh().date == DemoFixture.reference)
    try await engine.unlinkServer()
    #expect(try await engine.loadCachedEvaluation(now: now) == nil)
    await #expect(throws: RitmoClientError.unconfigured) { try await engine.refresh() }
}

@Test func coalescesAndBacksOff() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let time = OSAllocatedUnfairLock(initialState: now)
    let stub = Stub(paused: true)
    let engine = RitmoClientEngine(store: box.store, transport: stub, clock: { time.withLock { $0 } })
    let first = Task { try await engine.refresh() }
    await stub.waitForRequest()
    let second = Task { try await engine.refresh(force: true) }
    try await Task.sleep(for: .milliseconds(50))
    await stub.release()
    _ = try await (first.value, second.value)
    #expect(await stub.calls == 1)
    await stub.respond(.failure(.timeout))
    for delay: Double in [30, 60, 120, 240, 480, 900, 900] {
        await #expect(throws: RitmoClientError.timeout) { try await engine.refresh() }
        let date = time.withLock { $0.addingTimeInterval(delay) }
        await #expect(throws: RitmoClientError.retryAfter(date)) { try await engine.refresh() }
        time.withLock { $0 = date }
    }
    await #expect(throws: RitmoClientError.timeout) { try await engine.refresh(force: true) }
    let next = time.withLock { $0.addingTimeInterval(30) }
    await #expect(throws: RitmoClientError.retryAfter(next)) { try await engine.refresh() }
    await stub.respond(.success(data()))
    try await engine.refresh(force: true)
    await stub.respond(.failure(.network))
    await #expect(throws: RitmoClientError.network) { try await engine.refresh() }
    await #expect(throws: RitmoClientError.retryAfter(next)) { try await engine.refresh() }
}

@Test func ignoresOlderSnapshotFromSameGeneration() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    try box.save(data([account("b")], generated: "2027-01-11T09:30:01Z"), at: now.addingTimeInterval(1))
    #expect(throws: RitmoClientError.superseded) { try box.save(data(), at: now.addingTimeInterval(2)) }
    #expect(try box.cache().snapshot.accounts.map(\.id) == ["b"])
}

@Test func transientFailureShowsHistoryUntilSuccess() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let stub = Stub(.failure(.serverError(503)))
    let engine = RitmoClientEngine(store: box.store, transport: stub, clock: { now })
    await #expect(throws: RitmoClientError.serverError(503)) { try await engine.refresh() }
    let snapshot = try #require(try await engine.loadCachedEvaluation(now: now))
    #expect(snapshot.groups[0].average == nil)
    #expect(snapshot.groups[0].rows[0].historicalRemaining == 0.46)
    #expect(snapshot.groups[0].rows[0].forecast == nil)
    await stub.respond(.success(data()))
    try await engine.refresh(force: true)
    #expect(try await engine.loadCachedEvaluation(now: now)?.groups[0].average?.remaining == 0.46)
}

@Test func revocationAlsoRemovesAnAlreadyCommittedSuccess() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let delayedDenial = Stub(.failure(.accessDenied), paused: true)
    let other = try SharedQuotaStore(directory: box.directory, notifier: {})
    let widget = RitmoClientEngine(store: other, transport: delayedDenial, clock: { now })
    let app = RitmoClientEngine(store: box.store, transport: Stub(.success(data([account("b")]))), clock: { now })
    let pending = Task { try await widget.refresh() }
    await delayedDenial.waitForRequest()
    try await app.refresh()
    #expect(try box.cache().snapshot.accounts.map(\.id) == ["b"])
    await delayedDenial.release()
    await #expect(throws: RitmoClientError.accessDenied) { try await pending.value }
    #expect(try await app.loadCachedEvaluation(now: now) == nil)
    #expect(try box.store.settings().accessState == .revoked)
    #expect(!FileManager.default.fileExists(atPath: box.cacheFile.path))
}

@Test(arguments: [true, false])
func contractWarningsSurviveAcrossProcessesUntilValidResponse(incompatible: Bool) async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let broken = incompatible ? Data(#"{"version":2}"#.utf8) : Data()
    let error: RitmoClientError = incompatible ? .incompatibleVersion(2) : .invalidPayload
    let warning: ContractWarning = incompatible ? .incompatibleVersion(2) : .invalidPayload
    let stub = Stub(.success(broken))
    let engine = RitmoClientEngine(store: box.store, transport: stub, clock: { now })
    await #expect(throws: error) { try await engine.refresh() }
    let other = RitmoClientEngine(store: try SharedQuotaStore(directory: box.directory, notifier: {}))
    let copy = try #require(try await other.loadCachedEvaluation(now: now.addingTimeInterval(10)))
    #expect(copy.contractWarning == warning)
    #expect(copy.receivedAt == now)
    #expect(copy.groups[0].average == nil)
    let row = copy.groups[0].rows[0]
    #expect(row.reading.checkedAt == now && row.historicalRemaining == 0.46)
    #expect(row.summary == nil && row.forecast == nil && row.secondsLeft == nil)
    await stub.respond(.success(data()))
    let recovered = try await engine.refresh()
    #expect(recovered.contractWarning == nil)
    #expect(try await other.loadCachedEvaluation(now: now)?.groups[0].average?.percentage == "46%")
    await stub.respond(.success(broken))
    await #expect(throws: error) { try await engine.refresh() }
    await stub.respond(.success(data()))
    try await engine.configureServer(candidate)
    #expect(try box.store.settings().contractWarning == nil)
    await stub.respond(.success(broken))
    await #expect(throws: error) { try await engine.refresh() }
    try await engine.unlinkServer()
    #expect(try box.store.settings().contractWarning == nil)
}

@Test func lateRefreshReturnsNewerCacheFromSameScope() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let late = Stub(paused: true)
    let app = RitmoClientEngine(store: box.store, transport: late, clock: { now })
    let request = Task { try await app.refresh() }
    await late.waitForRequest()
    let other = try SharedQuotaStore(directory: box.directory, notifier: {})
    let newer = data([account("b")], generated: "2027-01-11T09:30:01Z")
    try other.save(SnapshotParser.parse(newer), origin: origin, generation: 1, now: now)
    await late.release()
    let result = try await request.value
    #expect(result.groups[0].rows.map(\.reading.accountID) == ["b"])
    #expect(result.groups[0].average?.percentage == "46%")
}

@Test func validOlderResponseClearsWarningWithoutReplacingNewerCopy() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate(data([account("b")], generated: "2027-01-11T09:30:01Z"))
    let stub = Stub(.success(Data()))
    let engine = RitmoClientEngine(store: box.store, transport: stub, clock: { now })
    await #expect(throws: RitmoClientError.invalidPayload) { try await engine.refresh() }
    await stub.respond(.success(data()))
    let result = try await engine.refresh()
    #expect(result.contractWarning == nil)
    #expect(result.groups[0].rows[0].reading.accountID == "b")
    #expect(result.groups[0].average?.percentage == "46%")
}

@Test func validationCannotSurviveRevocationBeforeConfirmation() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let engine = RitmoClientEngine(store: box.store, transport: Stub(), clock: { now })
    let tested = try await engine.prepareConnection(to: candidate)
    try box.store.applyRevocation(forOrigin: origin, generation: 1)
    await #expect(throws: RitmoClientError.superseded) { try await engine.activate(tested) }
    #expect(try box.store.settings().accessState == .revoked)
    #expect(try box.store.load(now: now).cache == nil)
}
