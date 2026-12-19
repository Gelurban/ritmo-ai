import Foundation
import RitmoClient
import WidgetKit

/// One engine per extension process shares in-flight requests and retry deadlines.
/// Tests use an independent client per temporary container.
actor WidgetClient {
    static let shared = WidgetClient()
    let clock: @Sendable () -> Date
    private let container: SharedContainer
    private let transport: any RitmoTransport
    private var session: (SharedQuotaStore, RitmoClientEngine)?

    init(container: SharedContainer = SharedContainer(),
         transport: any RitmoTransport = URLSessionRitmoTransport(timeout: 7),
         clock: @escaping @Sendable () -> Date = Date.init) {
        self.container = container
        self.transport = transport
        self.clock = clock
    }

    func connect() throws -> (SharedQuotaStore, RitmoClientEngine) {
        if let session { return session }
        let store = try container.quotaStore()
        let created = (store, RitmoClientEngine(store: store, transport: transport, clock: clock))
        session = created
        return created
    }
}

struct RitmoTimelineProvider: AppIntentTimelineProvider {
    var client: WidgetClient = .shared
    var reload: @Sendable () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: "RitmoSemanal") }

    func placeholder(in context: Context) -> RitmoEntry {
        .preview(at: client.clock(), family: context.family)
    }

    func snapshot(for configuration: RitmoWidgetIntent, in context: Context) async -> RitmoEntry {
        if context.isPreview {
            return .preview(at: client.clock(), family: context.family, provider: configuration.filter.provider)
        }
        return await plan(for: configuration.filter, family: context.family, allowNetwork: false).entries[0]
    }

    func timeline(for configuration: RitmoWidgetIntent, in context: Context) async -> Timeline<RitmoEntry> {
        await plan(for: configuration.filter, family: context.family).timeline
    }

    func plan(for filter: WidgetProviderFilter, family: WidgetFamily, allowNetwork: Bool = true) async -> WidgetPlan {
        let planner = WidgetTimelinePlanner(family: family, provider: filter.provider)
        let clock = client.clock
        do {
            let (store, engine) = try await client.connect()
            let start = clock()
            let initial = try await engine.loadSharedState(now: start)
            var failedCache: QuotaCache?
            if allowNetwork && planner.requiresRefresh(settings: initial.settings, cache: initial.cache, now: start) {
                do {
                    try await engine.refresh()
                } catch RitmoClientError.accessDenied {
                    // The engine has already atomically invalidated this generation.
                    reload()
                } catch RitmoClientError.storage {
                    // In particular, never fall back to quotas if persisting a denial failed.
                    throw RitmoClientError.storage
                } catch {
                    failedCache = initial.cache
                }
            }
            // Re-read authorization, privacy and the winning cache together after any suspension.
            let latest = try await engine.loadSharedState(now: clock())
            return try verifiedPlan(planner, store: store, state: latest, failedCache: failedCache)
        } catch {
            let now = clock()
            return WidgetPlan(entries: [.empty(at: now, "No se pudo leer la copia local.")],
                              reload: now.addingTimeInterval(1_200))
        }
    }

    /// A privacy change requires a new presentation, but only a newer copy or
    /// another server can supersede a failed refresh.
    func verifiedPlan(_ planner: WidgetTimelinePlanner, store: SharedQuotaStore,
                      state: (settings: QuotaSettings, cache: QuotaCache?), failedCache: QuotaCache?) throws -> WidgetPlan {
        func build(_ state: (settings: QuotaSettings, cache: QuotaCache?)) -> WidgetPlan {
            let failed = failedCache.map {
                $0.generation == state.settings.generation && $0.origin == state.settings.origin &&
                    $0.receivedAt == state.cache?.receivedAt
            } ?? false
            return planner.plan(settings: state.settings, cache: state.cache, now: client.clock(), failed: failed)
        }
        let result = build(state)
        guard try store.settings() != state.settings else { return result }
        return try build(store.load(now: client.clock()))
    }
}
