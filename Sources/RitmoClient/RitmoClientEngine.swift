import Foundation
import QuotaCore

public actor RitmoClientEngine {
    public struct Candidate: Sendable {
        public let origin: ServerOrigin
        public let payload: QuotasPayload
        fileprivate let expected: QuotaSettings
        fileprivate let receivedAt: Date
    }

    /// The UI must never combine an evaluation and authorization from separate reads.
    public struct CachedState: Sendable {
        public let settings: QuotaSettings
        public let evaluation: QuotaSnapshot?
        public let interval: TimeInterval
        public let accountOrder: [String]
        public let retryAfter: Date?
    }

    private struct Scope: Hashable {
        let origin: ServerOrigin
        let generation: UInt64
    }

    private let store: SharedQuotaStore
    private let transport: any RitmoTransport
    private let clock: @Sendable () -> Date
    private var requests: [Scope: Task<Void, Error>] = [:]
    private var retry: (scope: Scope, delay: TimeInterval, date: Date, previousReceipt: Date?)?

    public init(store: SharedQuotaStore, transport: any RitmoTransport = URLSessionRitmoTransport(),
                clock: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.transport = transport
        self.clock = clock
    }

    /// Candidate requests have no authority over the active configuration.
    public func testConnection(to origin: ServerOrigin) async throws -> QuotasPayload {
        do {
            return try SnapshotParser.parse(await transport.fetch(from: origin))
        } catch let error as RitmoClientError {
            throw error
        } catch URLError.timedOut {
            throw RitmoClientError.timeout
        } catch {
            throw RitmoClientError.network
        }
    }

    public func prepareConnection(to origin: ServerOrigin) async throws -> Candidate {
        let expected = try store.settings()
        let payload = try await testConnection(to: origin)
        return Candidate(origin: origin, payload: payload, expected: expected, receivedAt: clock())
    }

    @discardableResult
    public func activate(_ candidate: Candidate) throws -> QuotaSnapshot {
        let generation = try store.activate(candidate.origin, expected: candidate.expected,
                                            snapshot: candidate.payload, now: candidate.receivedAt)
        retry = nil
        return try evaluation(for: Scope(origin: candidate.origin, generation: generation), now: clock())
    }

    @discardableResult
    public func configureServer(_ origin: ServerOrigin) async throws -> QuotaSnapshot {
        try await activate(prepareConnection(to: origin))
    }

    public func updatePreferences(compact: Bool? = nil, aliases: Bool? = nil) throws {
        try store.updatePreferences(menuBarCompact: compact, showAliasesInWidgets: aliases)
    }

    public func switchToDemo() throws {
        try store.reset(mode: .demo)
        retry = nil
    }

    public func unlinkServer() throws {
        try store.reset(mode: .live)
        retry = nil
    }

    public func loadCachedEvaluation(now: Date) throws -> QuotaSnapshot? {
        try loadCachedState(now: now).evaluation
    }

    /// A successful write by the other process supersedes the failed request,
    /// even if the write happened while the request was still in flight.
    public func loadSharedState(now: Date) throws -> (settings: QuotaSettings, cache: QuotaCache?) {
        let (settings, cache) = try store.load(now: now)
        if let retry, !settings.matches(retry.scope.origin, retry.scope.generation)
            || (cache?.receivedAt ?? .distantPast) > (retry.previousReceipt ?? .distantPast) {
            self.retry = nil
        }
        return (settings, cache)
    }

    public func loadCachedState(now: Date) throws -> CachedState {
        let (settings, cache) = try loadSharedState(now: now)
        let evaluation: QuotaSnapshot?
        if settings.mode == .demo {
            evaluation = DemoFixture.snapshot
        } else if let cache {
            evaluation = cache.evaluate(at: now, historical: retry != nil, contractWarning: settings.contractWarning)
        } else if settings.accessState == .active, let warning = settings.contractWarning {
            evaluation = QuotaSnapshot(readings: [], at: now, interval: 0, contractWarning: warning)
        } else {
            evaluation = nil
        }
        return CachedState(settings: settings, evaluation: evaluation,
                           interval: Double(cache?.snapshot.intervalSeconds ?? 300),
                           accountOrder: cache?.snapshot.accounts.map(\.id) ?? [], retryAfter: retry?.date)
    }

    public func resolveLinkToken(_ token: String) throws -> RowKey? {
        guard !token.isEmpty else { return nil }
        return try loadCachedEvaluation(now: clock())?.groups.lazy.flatMap(\.rows)
            .first { $0.reading.token == token }?.id
    }

    @discardableResult
    public func refresh(force: Bool = false) async throws -> QuotaSnapshot {
        let settings = try retry == nil ? store.settings() : loadSharedState(now: clock()).settings
        if settings.mode == .demo { return DemoFixture.snapshot }
        if settings.accessState == .revoked { throw RitmoClientError.accessDenied }
        guard let origin = settings.origin, settings.accessState == .active else {
            throw RitmoClientError.unconfigured
        }
        let scope = Scope(origin: origin, generation: settings.generation)
        if let request = requests[scope] {
            try await request.value
        } else {
            if !force, let retry, retry.scope == scope, retry.date > clock() {
                throw RitmoClientError.retryAfter(retry.date)
            }
            let request = Task { try await self.update(scope, force: force) }
            requests[scope] = request
            try await request.value
        }
        // Every waiter re-reads shared authorization, even after a successful write.
        return try evaluation(for: scope, now: clock())
    }

    private func evaluation(for scope: Scope, now: Date) throws -> QuotaSnapshot {
        let state = try store.load(now: now)
        guard state.settings.matches(scope.origin, scope.generation), let cache = state.cache else {
            throw RitmoClientError.superseded
        }
        return cache.evaluate(at: now, contractWarning: state.settings.contractWarning)
    }

    private func update(_ scope: Scope, force: Bool) async throws {
        defer { requests[scope] = nil }
        let initial = try loadSharedState(now: clock())
        guard initial.settings.matches(scope.origin, scope.generation) else {
            throw RitmoClientError.superseded
        }
        do {
            let payload = try await testConnection(to: scope.origin)
            try store.save(payload, origin: scope.origin, generation: scope.generation, now: clock())
            retry = nil
        } catch let error as RitmoClientError {
            if error == .accessDenied {
                guard try store.applyRevocation(forOrigin: scope.origin, generation: scope.generation) else {
                    throw RitmoClientError.superseded
                }
            } else {
                guard try store.settings().matches(scope.origin, scope.generation) else {
                    throw RitmoClientError.superseded
                }
                switch error {
                case .superseded:
                    // The scope still matches. Every waiter will re-read the newer shared cache.
                    retry = nil
                    return
                case .clientError(408), .clientError(429): break
                case .invalidPayload, .unexpectedResponse, .redirectBlocked, .clientError:
                    retry = nil
                    try store.record(.invalidPayload, origin: scope.origin, generation: scope.generation)
                case .incompatibleVersion(let version):
                    retry = nil
                    try store.record(.incompatibleVersion(version), origin: scope.origin, generation: scope.generation)
                default: break
                }
                if error.transient {
                    let delay: TimeInterval
                    if !force, let retry, retry.scope == scope {
                        delay = min(retry.delay * 2, 900)
                    } else {
                        delay = 30
                    }
                    let now = clock()
                    retry = (scope, delay, now.addingTimeInterval(delay), initial.cache?.receivedAt)
                }
            }
            throw error
        }
    }
}
