import Foundation
import QuotaCore
import RitmoClient
import RitmoUI
import WidgetKit

struct RitmoEntry: TimelineEntry, Sendable {
    let date: Date
    let content: WidgetPresentation?
    let message: String?

    static func preview(at date: Date, family: WidgetFamily, provider: Provider? = nil) -> Self {
        let demo = WidgetPresentation(snapshot: DemoFixture.snapshot, family: family,
                                      provider: provider, useIndices: false)
        return Self(date: date, content: demo, message: nil)
    }

    static func empty(at date: Date, _ message: String) -> Self {
        Self(date: date, content: nil, message: message)
    }
}

struct WidgetPlan: Sendable {
    let entries: [RitmoEntry]
    let reload: Date?

    var timeline: Timeline<RitmoEntry> {
        Timeline(entries: entries, policy: reload.map(TimelineReloadPolicy.after) ?? .never)
    }
}

struct WidgetTimelinePlanner {
    let family: WidgetFamily
    let provider: Provider?

    func requiresRefresh(settings: QuotaSettings, cache: QuotaCache?, now: Date) -> Bool {
        guard settings.mode == .live, settings.accessState == .active else { return false }
        guard let cache, settings.contractWarning == nil else { return true }
        let accounts = cache.snapshot.accounts
        guard !accounts.isEmpty else { return true }
        let boundary = now.addingTimeInterval(TimelineBuilder.spacing)
        let age = Double(cache.snapshot.intervalSeconds) * 2
        let generated = cache.snapshot.generatedAt
        return accounts.contains { account in
            // A recent server response already confirms these accounts have no live sample.
            if account.checkedAt == nil || account.status == .unavailable || account.status == .stale {
                return generated > now || generated.addingTimeInterval(age) < boundary
            }
            guard let checked = account.checkedAt, checked <= now, checked.addingTimeInterval(age) >= boundary,
                  cache.retentionEnd(for: account) >= boundary, account.status == .ok,
                  !account.windows.isEmpty, account.invalidKeys.isEmpty else { return true }
            return account.windows.contains { window in
                guard let reset = window.resetsAt else { return false }
                return reset < boundary || reset.timeIntervalSince(now) > window.durationMinutes * 60
            }
        }
    }

    func plan(settings: QuotaSettings, cache: QuotaCache?, now: Date, failed: Bool = false) -> WidgetPlan {
        let regular = now.addingTimeInterval(1_200)
        if settings.mode == .demo {
            return WidgetPlan(entries: [.preview(at: now, family: family, provider: provider)], reload: nil)
        }
        switch settings.accessState {
        case .unconfigured:
            return WidgetPlan(entries: [.empty(at: now, "Abre Ritmo para conectar el servidor.")], reload: nil)
        case .revoked:
            return WidgetPlan(entries: [.empty(at: now, PanelWarning.denied.message)], reload: nil)
        case .active: break
        }
        guard let cache, cache.generation == settings.generation, cache.origin == settings.origin else {
            return WidgetPlan(entries: [.empty(at: now, settings.contractWarning?.label ?? "Sin conexión")],
                              reload: regular)
        }
        let accounts = cache.snapshot.accounts.filter { provider == nil || $0.provider == provider }
        guard !accounts.isEmpty else {
            return WidgetPlan(entries: [.empty(at: now, "Sin cuentas disponibles")], reload: regular)
        }

        let schedule = TimelineBuilder(accounts: accounts, cache: cache, now: now)
        let original = cache.evaluate(at: cache.snapshot.generatedAt)
        let entries = schedule.dates.map { date -> RitmoEntry in
            // The interval is half open. A deadline exactly five minutes away
            // gets its own entry, earlier deadlines are reflected immediately.
            let boundary = date.addingTimeInterval(TimelineBuilder.spacing)
            guard schedule.end >= boundary else {
                return .empty(at: date, "Sin datos recientes. Abre Ritmo para actualizar.")
            }
            let current = cache.evaluate(at: date, historical: failed, contractWarning: settings.contractWarning,
                                         validBefore: boundary)
            let content = WidgetPresentation(snapshot: current, family: family, provider: provider,
                                             useIndices: !settings.showAliasesInWidgets, original: original)
            return RitmoEntry(date: date, content: content, message: nil)
        }
        return WidgetPlan(entries: entries, reload: schedule.reload)
    }
}

/// Every entry covers at least five minutes. Events inside that interval are
/// handled by the evaluation's exclusive upper bound, not an extra timer.
private struct TimelineBuilder {
    static let spacing: TimeInterval = 300
    let dates: [Date]
    let end: Date
    let reload: Date

    init(accounts: [QuotasPayload.Account], cache: QuotaCache, now: Date) {
        let age = Double(cache.snapshot.intervalSeconds) * 2
        let retention = accounts.map(cache.retentionEnd(for:))
        end = min(retention.max() ?? now, now.addingTimeInterval(86_400))
        let expirations = accounts.compactMap { $0.checkedAt?.addingTimeInterval(age) }
        let ids = Set(accounts.map(\.id))
        let known = cache.knownResets.compactMap { ids.contains($0.key.accountID) ? $0.value : nil }
        let windows = accounts.flatMap(\.windows)
        let resets = windows.compactMap(\.resetsAt) + known
        let creditExpirations = windows.flatMap { $0.resetCredits?.expirations ?? [] }
        let earliest = now.addingTimeInterval(Self.spacing)
        reload = min(now.addingTimeInterval(1_200), resets.filter { $0 > earliest }.min() ?? .distantFuture,
                     creditExpirations.filter { $0 > earliest }.min() ?? .distantFuture,
                     retention.filter { $0 > now }.min() ?? .distantFuture)
        var scheduled = [now]
        var last = now
        for event in Set(expirations + resets + creditExpirations + retention).sorted() where event <= end {
            if event.timeIntervalSince(last) >= Self.spacing {
                scheduled.append(event)
                last = event
            }
        }
        dates = scheduled
    }
}
