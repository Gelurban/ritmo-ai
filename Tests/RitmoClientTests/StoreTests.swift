import Foundation
import QuotaCore
import Testing
@testable import RitmoClient

struct Sandbox {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store: SharedQuotaStore
    var cacheFile: URL { directory.appending(path: "cache.json") }

    init(notify: @escaping @Sendable () -> Void = {}) throws {
        store = try SharedQuotaStore(directory: directory, notifier: notify)
    }

    func clean() throws { try FileManager.default.removeItem(at: directory) }

    func activate(_ input: Data = data()) throws {
        _ = try store.activate(origin, expected: store.settings(), snapshot: SnapshotParser.parse(input), now: now)
    }

    func save(_ input: Data, at date: Date = now) throws {
        try store.save(SnapshotParser.parse(input), origin: origin, generation: 1, now: date)
    }

    func cache(at date: Date = now) throws -> QuotaCache {
        try #require(store.load(now: date).cache)
    }
}

@Test func retentionPerAccountAndBackupExclusion() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    let input = data([account(checked: "2027-01-10T09:30:00Z", windows: [weekly, fable]), account("b")])
    try box.activate(input)
    #expect(try box.cache().snapshot.accounts.map(\.windows.count) == [2, 1])
    let later = now.addingTimeInterval(1)
    let pruned = try box.cache(at: later)
    #expect(pruned.snapshot.accounts.map(\.windows.count) == [0, 1])
    #expect(pruned.knownResets.keys.allSatisfy { $0.accountID == "b" })
    try box.save(input, at: later)
    let persisted = try JSONDecoder().decode(QuotaCache.self, from: Data(contentsOf: box.cacheFile))
    #expect(persisted.snapshot.accounts.map(\.windows.count) == [0, 1])
    #expect(try box.cacheFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@Test func membershipAliasesResetsAndTokens() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate(data([account(windows: [weekly, fable]), account("b")]))
    let initial = try box.cache()
    let alias = String(repeating: "A", count: 32)
    try box.save(data([account("b"), account(alias: alias), account("c")]))
    let updated = try box.cache()
    let snapshot = updated.evaluate(at: now)
    #expect(snapshot.groups[0].rows.map(\.reading.accountID) == ["b", "a", "c"])
    #expect(snapshot.groups[0].rows[1].reading.alias == alias)
    #expect(snapshot.groups[1].rows.map(\.accountIndex) == [1, 2, 3])
    #expect(snapshot.providers.first?.alert == .missing)
    #expect(snapshot.groups[0].average != nil && snapshot.groups[1].average == nil)
    #expect(initial.rowTokens.allSatisfy { updated.rowTokens[$0.key] == $0.value })
    #expect(Set(updated.rowTokens.values).count == 6)
    let reset = now.addingTimeInterval(300)
    #expect(updated.evaluate(at: reset).groups[1].rows[1].availability == .awaitingReset)
    try box.save(data([account(checked: "2027-01-11T09:35:01Z", windows: [])]), at: reset.addingTimeInterval(1))
    let newer = try box.cache(at: reset.addingTimeInterval(1))
    #expect(newer.knownResets.isEmpty)
    #expect(newer.evaluate(at: reset.addingTimeInterval(1)).groups[1].rows[0].availability == .noReading)
    try box.save(data([account("b")]))
    let latest = try box.cache()
    #expect(latest.fableAccounts.isEmpty)
    #expect(latest.rowTokens.keys.allSatisfy { $0.accountID == "b" })
    #expect(latest.knownResets.keys.allSatisfy { $0.accountID == "b" })
    #expect(latest.evaluate(at: now).groups[1].neverReportedFable)
}

@Test func concurrentStoreTransactions() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let other = try SharedQuotaStore(directory: box.directory, notifier: {})
    let tokens = try box.cache().rowTokens
    let snapshot = try SnapshotParser.parse(data())
    try await withThrowingTaskGroup(of: Void.self) { tasks in
        for index in 0..<40 {
            tasks.addTask {
                let store = index.isMultiple(of: 2) ? box.store : other
                switch index % 4 {
                case 0: try store.updatePreferences(menuBarCompact: true)
                case 1: try store.updatePreferences(showAliasesInWidgets: true)
                default: try store.save(snapshot, origin: origin, generation: 1, now: now)
                }
                #expect(try store.load(now: now).cache?.rowTokens == tokens)
            }
        }
        try await tasks.waitForAll()
    }
    let settings = try other.settings()
    #expect(settings.menuBarCompact && settings.showAliasesInWidgets)
    #expect(try box.cache().rowTokens == tokens)
}

@Test func omittedResetKeepsItsOwnRetentionClock() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    let afterReset = now.addingTimeInterval(301)
    try box.save(data([account(checked: nil, status: "unavailable", windows: [])]), at: afterReset)
    let cached = try box.cache(at: afterReset)
    #expect(cached.evaluate(at: afterReset).groups[0].rows[0].availability == .awaitingReset)
    let expired = now.addingTimeInterval(86_401)
    #expect(try box.cache(at: expired).knownResets.isEmpty)
    #expect(cached.evaluate(at: expired).groups[0].rows[0].availability == .noReading)
}

@Test func corruptCacheIsDiscardedWithoutLosingAuthorization() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate()
    for broken in ["{", #"{"origin":"http://bad.invalid"}"#] {
        try Data(broken.utf8).write(to: box.cacheFile)
        let state = try box.store.load(now: now)
        #expect(state.settings.matches(origin, 1))
        #expect(state.cache == nil)
        #expect(!FileManager.default.fileExists(atPath: box.cacheFile.path))
        try box.save(data())
    }
    #expect(try box.store.applyRevocation(forOrigin: origin, generation: 1))
}

@Test func corruptSettingsInvalidateBothCacheAndPendingRequests() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    let file = box.directory.appending(path: "settings.json")
    try box.activate()
    try box.store.updatePreferences(menuBarCompact: true, showAliasesInWidgets: true)
    try Data("{".utf8).write(to: file)
    #expect(try !box.store.applyRevocation(forOrigin: origin, generation: 1))
    let state = try box.store.settings()
    #expect(state.origin == nil && state.accessState == .unconfigured)
    #expect(!state.menuBarCompact && !state.showAliasesInWidgets)
    #expect(state.generation != 1)
    #expect(!FileManager.default.fileExists(atPath: box.cacheFile.path))
    #expect(try JSONDecoder().decode(QuotaSettings.self, from: Data(contentsOf: file)) == state)
    try box.activate()
    #expect(throws: RitmoClientError.superseded) { try box.save(data()) }
    try Data(#"{"origin":"http://bad.invalid"}"#.utf8).write(to: file)
    try await RitmoClientEngine(store: box.store).unlinkServer()
    #expect(try box.store.settings().origin == nil)
    #expect(!FileManager.default.fileExists(atPath: box.cacheFile.path))
}

@Test func olderSettingsAndCacheSupplyPrivacySafeDefaults() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate(data([account(windows: [weekly, fable])]))
    let settings = #"{"origin":"https://one.invalid","generation":1,"accessState":"active","extra":true}"#
    try Data(settings.utf8).write(to: box.directory.appending(path: "settings.json"))
    var cache = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: box.cacheFile)) as? [String: Any])
    for key in ["knownResets", "resetSamples", "firstReceipts", "rowTokens", "fableAccounts"] { cache[key] = nil }
    var payload = try #require(cache["snapshot"] as? [String: Any])
    var accounts = try #require(payload["accounts"] as? [[String: Any]])
    accounts[0]["invalidKeys"] = nil
    var windows = try #require(accounts[0]["windows"] as? [[String: Any]])
    for index in windows.indices { windows[index]["resetCredits"] = nil }
    accounts[0]["windows"] = windows
    payload["accounts"] = accounts
    cache["snapshot"] = payload
    try JSONSerialization.data(withJSONObject: cache).write(to: box.cacheFile)
    let state = try box.store.load(now: now)
    #expect(state.settings.matches(origin, 1))
    #expect(!state.settings.menuBarCompact && !state.settings.showAliasesInWidgets)
    let restored = try #require(state.cache)
    #expect(restored.snapshot.accounts[0].invalidKeys.isEmpty)
    #expect(restored.snapshot.accounts[0].windows.allSatisfy { $0.resetCredits == nil })
    #expect(restored.fableAccounts == ["a"])
    #expect(restored.rowTokens.count == 2)
    #expect(try box.cache().rowTokens == restored.rowTokens)
    #expect(restored.evaluate(at: now).groups[0].average?.percentage == "46%")
}

@Test func reactivatingSameActiveOriginRotatesLinksAndKeepsMembershipHistory() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate(data([account(windows: [weekly, fable])]))
    let old = try box.cache()
    try box.activate(data([account(windows: [])]))
    let current = try box.cache()
    #expect(current.generation == old.generation + 1)
    #expect(current.rowTokens.keys == old.rowTokens.keys)
    #expect(Set(current.rowTokens.values).isDisjoint(with: old.rowTokens.values))
    let previousLink = try #require(old.evaluate(at: now).groups.first?.rows.first?.url)
    #expect(current.evaluate(at: now).rowID(for: previousLink) == nil)
    #expect(current.knownResets == old.knownResets)
    #expect(current.fableAccounts == old.fableAccounts)
    #expect(try box.store.applyRevocation(forOrigin: origin, generation: current.generation))
    try box.activate(data([account(windows: [])]))
    let fresh = try box.cache()
    #expect(fresh.rowTokens != old.rowTokens)
    #expect(fresh.knownResets.isEmpty && fresh.fableAccounts.isEmpty)
}

@Test func futureServerClockCannotBlockReplacement() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate(data(generated: "2027-01-11T09:31:01Z"))
    try box.save(data([account("b")]))
    #expect(try box.cache().snapshot.accounts.map(\.id) == ["b"])
}

@Test func futureSampleRetentionIsBoundedByReceipt() throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    let response = data([account(checked: "2028-01-11T09:30:00Z")])
    try box.activate(response)
    let initial = try box.cache()
    #expect(initial.evaluate(at: now).groups[0].rows[0].availability == .futureSample)
    let expired = now.addingTimeInterval(86_401)
    #expect(initial.evaluate(at: expired).groups[0].rows[0].reading.quota == nil)
    try box.save(response, at: now.addingTimeInterval(60))
    try box.save(response, at: now.addingTimeInterval(3600))
    let pruned = try box.cache(at: expired)
    #expect(pruned.snapshot.accounts[0].windows.isEmpty && pruned.knownResets.isEmpty)
}

@Test func darwinChangeSubscriptionAcrossStores() async throws {
    let box = try Sandbox()
    defer { try? box.clean() }
    let name = SharedQuotaStore.changeName(appGroup: "group.test." + UUID().uuidString)
    let writer = try SharedQuotaStore(directory: box.directory, notificationName: name)
    let reader = try SharedQuotaStore(directory: box.directory, notificationName: name)
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    let observer = try reader.observeChanges { continuation.yield(()) }
    defer { withExtendedLifetime(observer) {} }
    try writer.updatePreferences(menuBarCompact: true)
    let timeout = Task {
        try await Task.sleep(for: .seconds(3))
        continuation.finish()
    }
    defer { timeout.cancel() }
    var iterator = stream.makeAsyncIterator()
    #expect(await iterator.next() != nil)
    #expect(try reader.settings().menuBarCompact)
}
