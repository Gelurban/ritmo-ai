import Foundation
import notify
import QuotaCore

public enum AccessState: String, Codable, Sendable { case unconfigured, active, revoked }
public enum Mode: String, Codable, Sendable { case demo, live }

public struct QuotaSettings: Codable, Equatable, Sendable {
    public internal(set) var origin: ServerOrigin?
    public internal(set) var generation: UInt64 = 0
    public internal(set) var accessState: AccessState = .unconfigured
    public internal(set) var mode: Mode = .live
    public internal(set) var menuBarCompact = false
    public internal(set) var showAliasesInWidgets = false
    public internal(set) var contractWarning: ContractWarning?

    init() {}

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        origin = try fields.decodeIfPresent(ServerOrigin.self, forKey: .origin)
        generation = try fields.decodeIfPresent(UInt64.self, forKey: .generation) ?? 0
        accessState = try fields.decodeIfPresent(AccessState.self, forKey: .accessState) ?? .unconfigured
        mode = try fields.decodeIfPresent(Mode.self, forKey: .mode) ?? .live
        menuBarCompact = try fields.decodeIfPresent(Bool.self, forKey: .menuBarCompact) ?? false
        showAliasesInWidgets = try fields.decodeIfPresent(Bool.self, forKey: .showAliasesInWidgets) ?? false
        contractWarning = try fields.decodeIfPresent(ContractWarning.self, forKey: .contractWarning)
    }

    mutating func advanceGeneration() {
        generation = generation == .max ? .random(in: 1...UInt64.max / 2) : generation + 1
        contractWarning = nil
    }

    func matches(_ origin: ServerOrigin, _ generation: UInt64) -> Bool {
        self.origin == origin && self.generation == generation && mode == .live && accessState == .active
    }
}

public struct QuotaCache: Codable, Sendable {
    public let origin: ServerOrigin
    public let generation: UInt64
    public let receivedAt: Date
    public private(set) var snapshot: QuotasPayload
    public private(set) var knownResets: [RowKey: Date] = [:]
    // A later poll can omit the window and even checkedAt. Keep the original retention clock.
    private var resetSamples: [RowKey: Date] = [:]
    // Polling the same future-dated sample must not restart its 24-hour clock.
    private var firstReceipts: [String: Date] = [:]
    public private(set) var fableAccounts: Set<String> = []
    public private(set) var rowTokens: [RowKey: String] = [:]

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // Never infer authorization or a new retention clock from local defaults.
        origin = try fields.decode(ServerOrigin.self, forKey: .origin)
        generation = try fields.decode(UInt64.self, forKey: .generation)
        receivedAt = try fields.decode(Date.self, forKey: .receivedAt)
        snapshot = try fields.decode(QuotasPayload.self, forKey: .snapshot)
        knownResets = try fields.decodeIfPresent([RowKey: Date].self, forKey: .knownResets) ?? [:]
        resetSamples = try fields.decodeIfPresent([RowKey: Date].self, forKey: .resetSamples) ?? [:]
        firstReceipts = try fields.decodeIfPresent([String: Date].self, forKey: .firstReceipts) ?? [:]
        fableAccounts = try fields.decodeIfPresent(Set<String>.self, forKey: .fableAccounts) ?? []
        rowTokens = try fields.decodeIfPresent([RowKey: String].self, forKey: .rowTokens) ?? [:]
    }

    init(origin: ServerOrigin, generation: UInt64, receivedAt: Date, snapshot: QuotasPayload,
         previous: QuotaCache?) {
        self.origin = origin
        self.generation = generation
        self.receivedAt = receivedAt
        self.snapshot = snapshot
        let previousTokens = previous?.generation == generation && previous?.origin == origin ? previous?.rowTokens : nil
        // Rebuild by current membership so deleted accounts cannot leave links or resets behind.
        for account in snapshot.accounts {
            if let checked = account.checkedAt, let previous,
               checked > previous.receivedAt || previous.firstReceipts[account.id] != nil,
               previous.snapshot.accounts.contains(where: { $0.id == account.id && $0.checkedAt == checked }) {
                firstReceipts[account.id] = previous.firstReceipts[account.id] ?? previous.receivedAt
            }
            for group in account.groups {
                let key = RowKey(accountID: account.id, key: group.key)
                rowTokens[key] = previousTokens?[key] ?? UUID().uuidString
                let window = account.windows.first { $0.key == group.key }
                if group == .claudeFable, window != nil || previous?.fableAccounts.contains(account.id) == true {
                    fableAccounts.insert(account.id)
                }
                if let window {
                    if let reset = window.resetsAt, let checked = account.checkedAt,
                       reset.timeIntervalSince(receivedAt) <= window.durationMinutes * 60 {
                        knownResets[key] = reset
                        resetSamples[key] = min(checked, firstReceipts[account.id] ?? receivedAt)
                    }
                } else if let reset = previous?.knownResets[key], account.checkedAt.map({ $0 <= reset }) ?? true {
                    knownResets[key] = reset
                    resetSamples[key] = previous?.resetSamples[key]
                }
            }
        }
        prune(at: receivedAt)
    }

    @discardableResult
    mutating func prune(at now: Date) -> Bool {
        var changed = false
        for index in snapshot.accounts.indices {
            let account = snapshot.accounts[index]
            // Populate missing metadata once when migrating an older cache.
            for group in account.groups {
                let key = RowKey(accountID: account.id, key: group.key)
                if rowTokens[key] == nil {
                    rowTokens[key] = UUID().uuidString
                    changed = true
                }
                if group == .claudeFable, account.windows.contains(where: { $0.key == group.key }),
                   fableAccounts.insert(account.id).inserted { changed = true }
            }
            if let checked = account.checkedAt, retained(checked, accountID: account.id, at: now) { continue }
            if !account.windows.isEmpty || !account.invalidKeys.isEmpty {
                snapshot.accounts[index].windows = []
                snapshot.accounts[index].invalidKeys = []
                changed = true
            }
        }
        for key in knownResets.keys {
            if let checked = resetSamples[key], retained(checked, accountID: key.accountID, at: now) { continue }
            resetSamples[key] = nil
            knownResets[key] = nil
            changed = true
        }
        return changed
    }

    public func retentionEnd(for account: QuotasPayload.Account) -> Date {
        retentionEnd(account.checkedAt ?? receivedAt, accountID: account.id)
    }

    private func retentionEnd(_ checked: Date, accountID: String) -> Date {
        min(checked, receivedAt, firstReceipts[accountID] ?? receivedAt).addingTimeInterval(86_400)
    }

    private func retained(_ checked: Date, accountID: String, at now: Date) -> Bool {
        now <= retentionEnd(checked, accountID: accountID)
    }

    public func evaluate(at now: Date, historical: Bool = false,
                         contractWarning: ContractWarning? = nil, validBefore: Date? = nil) -> QuotaSnapshot {
        func visible(_ checked: Date, _ id: String) -> Bool {
            let end = retentionEnd(checked, accountID: id)
            return now <= end && (validBefore.map { end >= $0 } ?? true)
        }
        let readings = snapshot.accounts.flatMap { account in
            account.groups.map { group in
                let key = RowKey(accountID: account.id, key: group.key)
                let window = account.windows.first { $0.key == group.key }
                let quota = account.checkedAt.flatMap { checked -> Quota? in
                    guard let window, visible(checked, account.id) else { return nil }
                    return Quota(remaining: window.remainingPercent / 100, resetsAt: window.resetsAt,
                                 duration: window.durationMinutes * 60, checkedAt: checked)
                }
                return QuotaReading(
                    accountID: account.id, alias: account.alias, group: group, token: rowTokens[key] ?? "",
                    quota: quota, previouslyReported: account.invalidKeys.contains(group.key) ||
                        (group == .claudeFable && fableAccounts.contains(account.id)),
                    status: (historical || contractWarning != nil) && account.status == .ok ? .stale : account.status,
                    checkedAt: account.checkedAt,
                    knownReset: resetSamples[key].flatMap {
                        visible($0, key.accountID) ? knownResets[key] : nil
                    },
                    bankedResets: quota == nil ? nil : window?.resetCredits,
                    plan: account.plan, weight: account.weight
                )
            }
        }
        return QuotaSnapshot(readings: readings, at: now, interval: Double(snapshot.intervalSeconds),
                             contractWarning: contractWarning, receivedAt: receivedAt, validBefore: validBefore)
    }
}

public struct SharedQuotaStore: Sendable {
    private let directory: URL
    private let notificationName: String
    private let notify: @Sendable () -> Void
    private var settingsFile: URL { directory.appending(path: "settings.json") }
    private var cacheFile: URL { directory.appending(path: "cache.json") }

    public init(directory: URL, notificationName: String? = nil,
                notifier: (@Sendable () -> Void)? = nil) throws {
        self.directory = directory
        let group = Bundle.main.object(forInfoDictionaryKey: "RitmoAppGroup") as? String
        let name = notificationName ?? Self.changeName(appGroup: group)
        self.notificationName = name
        self.notify = notifier ?? { _ = notify_post(name) }
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { throw RitmoClientError.storage }
    }

    static func changeName(appGroup: String?) -> String {
        guard let appGroup, !appGroup.isEmpty else { return "ritmo.shared.changed" }
        return appGroup + ".ritmo.shared.changed"
    }

    /// Retain the observer while subscribed. The notification carries no data or authority.
    public func observeChanges(_ handler: @escaping @Sendable () -> Void) throws -> CrossProcessChangeObserver {
        try CrossProcessChangeObserver(name: notificationName, handler: handler)
    }

    /// The directory is the single coordination item, including reads that may prune the cache.
    private func transaction<T>(_ body: (inout QuotaSettings) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        var recovered = false
        defer { if recovered { notify() } }
        NSFileCoordinator().coordinate(writingItemAt: directory, options: [], error: &error) { _ in
            result = Result {
                var settings = try read(QuotaSettings.self, at: settingsFile) {
                    var fresh = QuotaSettings()
                    fresh.generation = .random(in: (1 << 32)...UInt64.max / 2)
                    try removeCache()
                    try write(fresh, to: settingsFile)
                    recovered = true
                    return fresh
                } ?? QuotaSettings()
                if settings.accessState != .active || settings.origin == nil || settings.mode != .live {
                    try removeCache()
                }
                return try body(&settings)
            }
        }
        guard error == nil, let result else { throw RitmoClientError.storage }
        do { return try result.get() }
        catch let failure as RitmoClientError { throw failure }
        catch { throw RitmoClientError.storage }
    }

    private func read<T: Decodable>(_ type: T.Type, at file: URL, onCorrupt: () throws -> T?) throws -> T? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try Data(contentsOf: file)
        do { return try JSONDecoder().decode(type, from: data) }
        catch { return try onCorrupt() }
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        if file == cacheFile {
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }
    }

    private func removeCache() throws {
        if FileManager.default.fileExists(atPath: cacheFile.path) {
            try FileManager.default.removeItem(at: cacheFile)
        }
    }

    public func settings() throws -> QuotaSettings { try transaction { $0 } }

    public func updatePreferences(menuBarCompact: Bool? = nil, showAliasesInWidgets: Bool? = nil) throws {
        try transaction { settings in
            if let menuBarCompact { settings.menuBarCompact = menuBarCompact }
            if let showAliasesInWidgets { settings.showAliasesInWidgets = showAliasesInWidgets }
            try write(settings, to: settingsFile)
        }
        notify()
    }

    private func currentCache(_ settings: QuotaSettings, now: Date) throws -> QuotaCache? {
        guard settings.accessState == .active, settings.mode == .live,
              var cache = try read(QuotaCache.self, at: cacheFile, onCorrupt: {
                  try removeCache()
                  return nil
              }),
              settings.matches(cache.origin, cache.generation) else { return nil }
        if cache.prune(at: now) { try write(cache, to: cacheFile) }
        return cache
    }

    public func load(now: Date) throws -> (settings: QuotaSettings, cache: QuotaCache?) {
        try transaction { settings in (settings, try currentCache(settings, now: now)) }
    }

    func activate(_ origin: ServerOrigin, expected: QuotaSettings, snapshot: QuotasPayload, now: Date) throws -> UInt64 {
        let generation = try transaction { settings in
            guard settings.origin == expected.origin, settings.generation == expected.generation else {
                throw RitmoClientError.superseded
            }
            let previous = settings.origin == origin ? try currentCache(settings, now: now) : nil
            settings.advanceGeneration()
            settings.origin = origin
            settings.mode = .live
            settings.accessState = .active
            let cache = QuotaCache(origin: origin, generation: settings.generation, receivedAt: now,
                                   snapshot: snapshot, previous: previous)
            try write(cache, to: cacheFile)
            try write(settings, to: settingsFile)
            return settings.generation
        }
        notify()
        return generation
    }

    func save(_ payload: QuotasPayload, origin: ServerOrigin, generation: UInt64, now: Date) throws {
        let result = try transaction { settings in
            guard settings.matches(origin, generation) else { throw RitmoClientError.superseded }
            let previous = try currentCache(settings, now: now)
            let keepNewer = previous.map {
                $0.snapshot.generatedAt.timeIntervalSince(now) <= 60 && $0.snapshot.generatedAt > payload.generatedAt
            } ?? false
            if !keepNewer {
                let cache = QuotaCache(origin: origin, generation: generation, receivedAt: now,
                                       snapshot: payload, previous: previous)
                try write(cache, to: cacheFile)
            }
            // Even an older valid response confirms the contract is understood.
            let clearedWarning = settings.contractWarning != nil
            if clearedWarning {
                settings.contractWarning = nil
                try write(settings, to: settingsFile)
            }
            return (keptNewer: keepNewer, changed: !keepNewer || clearedWarning)
        }
        if result.changed { notify() }
        if result.keptNewer { throw RitmoClientError.superseded }
    }

    func record(_ warning: ContractWarning, origin: ServerOrigin, generation: UInt64) throws {
        try transaction { settings in
            guard settings.matches(origin, generation) else { throw RitmoClientError.superseded }
            settings.contractWarning = warning
            try write(settings, to: settingsFile)
        }
        notify()
    }

    @discardableResult
    public func applyRevocation(forOrigin origin: ServerOrigin, generation: UInt64) throws -> Bool {
        let revoked = try transaction { settings in
            guard settings.matches(origin, generation) else { return false }
            settings.advanceGeneration()
            settings.accessState = .revoked
            try write(settings, to: settingsFile)
            try removeCache()
            return true
        }
        if revoked { notify() }
        return revoked
    }

    func reset(mode: Mode) throws {
        try transaction { settings in
            settings.advanceGeneration()
            settings.mode = mode
            settings.origin = nil
            settings.accessState = .unconfigured
            try write(settings, to: settingsFile)
            try removeCache()
        }
        notify()
    }
}

public final class CrossProcessChangeObserver: Sendable {
    private let token: Int32

    fileprivate init(name: String, handler: @escaping @Sendable () -> Void) throws {
        var token: Int32 = 0
        guard notify_register_dispatch(name, &token, .main, { _ in handler() }) == NOTIFY_STATUS_OK else {
            throw RitmoClientError.storage
        }
        self.token = token
    }

    deinit { notify_cancel(token) }
}
