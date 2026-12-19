import Foundation
import Observation
import QuotaCore
import RitmoClient
import RitmoUI

@MainActor @Observable
final class RitmoAppModel {
    let panel = PanelState(connection: .unconfigured)
    private(set) var snapshot: QuotaSnapshot
    private(set) var panelVisible = false
    private(set) var lastRequest: Date?
    private(set) var nextLocalUpdate: Date?
    private var settings: QuotaSettings?
    private var interval: TimeInterval = 300
    private var retryAfter: Date?
    private var candidate: RitmoClientEngine.Candidate?
    private enum WidgetState: Equatable {
        case loaded(WidgetReloadDigest)
        case storageFailure(WidgetReloadDigest?)
    }

    private var widgetState: WidgetState?
    private var widgetTiming: WidgetTiming?
    private var lastWidgetReload: Date?
    private var observer: CrossProcessChangeObserver?
    private var readSequence = 0
    private var appliedSequence = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private(set) var request: Task<Void, Never>?

    private let engine: RitmoClientEngine
    private let store: SharedQuotaStore
    private let clock: @Sendable () -> Date
    private let login: any LoginItemControlling
    private let widgets: any WidgetReloader
    private let openURL: (URL) -> Void

    init(engine: RitmoClientEngine, store: SharedQuotaStore,
         clock: @escaping @Sendable () -> Date = Date.init,
         login: any LoginItemControlling, widgets: any WidgetReloader,
         openURL: @escaping (URL) -> Void) {
        self.engine = engine
        self.store = store
        self.clock = clock
        self.login = login
        self.widgets = widgets
        self.openURL = openURL
        snapshot = QuotaSnapshot(readings: [], at: clock(), interval: 0)
        readLogin()
    }

    func start() async {
        observer = try? store.observeChanges { [weak self] in
            Task { @MainActor in await self?.synchronize() }
        }
        await synchronize()
        if panel.connection.isActive { refresh() }
    }

    func openPanel(fromWidget: Bool = false) async {
        panelVisible = true
        readLogin()
        await synchronize()
        guard panelVisible, panel.connection.isActive else { return }
        // Links contain no timestamps. Repeat the widget's conservative freshness
        // check so even a recently opened panel can recover a historical entry.
        if fromWidget && (panel.warning != nil || snapshot.groups.flatMap(\.rows).contains(where: {
            guard let quota = $0.reading.quota else { return $0.availability == .awaitingReset }
            let boundary = clock().addingTimeInterval(300)
            return $0.summary == nil || quota.checkedAt.addingTimeInterval(interval * 2) < boundary ||
                (quota.resetsAt ?? .distantFuture) < boundary
        })) {
            refresh(force: true)
            return
        }
        guard panel.warning == nil || panel.warning == .offline || panel.warning == .storage,
              retryAfter.map({ $0 <= clock() }) ?? true else { return }
        if snapshot.receivedAt == nil || clock().timeIntervalSince(lastRequest ?? .distantPast) >= 60 {
            refresh()
        }
    }

    func closePanel() {
        panelVisible = false
        cancelRefresh()
        if panel.page != .connect && !(panel.connection == .unconfigured && !panel.candidate.isEmpty) {
            panel.show()
            candidate = nil
        }
        schedule()
    }

    private func cancelRefresh() {
        request?.cancel()
        panel.refreshing = false
    }

    func stop() {
        observer = nil
        timer?.cancel()
        cancelRefresh()
    }

    func wake() async {
        await synchronize()
        if panel.connection.isActive { refresh(force: true) }
    }

    var nextPoll: Date? {
        guard panel.connection.isActive, !panel.refreshing else { return nil }
        if let retryAfter { return retryAfter }
        let contractFailure = panel.warning == .invalid || panel.warning == .incompatible
        let delay = contractFailure ? max(interval, 900) : (panelVisible ? 60 : interval)
        return (lastRequest ?? clock()).addingTimeInterval(delay)
    }

    // One wake-up for both deadlines. A local tick never starts a request on its own.
    private func schedule() {
        timer?.cancel()
        let now = clock()
        nextLocalUpdate = nil
        guard panel.connection.isActive else { return }
        let rows = snapshot.groups.flatMap(\.rows)
        let reset = rows.compactMap { $0.reading.quota?.resetsAt ?? $0.reading.knownReset }
            .filter { $0 > snapshot.date }.min()
        let expiration = rows.compactMap { $0.bankedResets?.nextExpiration }.min()
        let local = min(now.addingTimeInterval(60), reset ?? .distantFuture, expiration ?? .distantFuture)
        nextLocalUpdate = local
        let deadline = min(local, nextPoll ?? .distantFuture)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSince(now)))) }
            catch { return }
            await self?.tick()
        }
    }

    func tick() async {
        await synchronize()
        if let nextPoll, nextPoll <= clock() { refresh() }
    }

    func refresh(force: Bool = false, test: Bool = false) {
        guard let settings, let origin = settings.origin, !panel.refreshing else { return }
        let unlock = test && settings.accessState == .revoked
        guard panel.connection.isActive || unlock else { return }
        lastRequest = clock()
        panel.refreshing = true
        panel.currentResult = nil
        schedule()
        request = Task {
            var failure: RitmoClientError?
            do {
                if unlock {
                    let tested = try await engine.prepareConnection(to: origin)
                    try Task.checkCancellation()
                    try await engine.activate(tested)
                } else {
                    try await engine.refresh(force: force)
                }
            } catch {
                failure = error as? RitmoClientError ?? .network
            }
            guard !Task.isCancelled else { return }
            await synchronize(storageFailure: failure == .storage)
            guard !Task.isCancelled, self.settings?.origin == origin,
                  self.settings?.generation == settings.generation || unlock ||
                  self.settings?.accessState == .revoked else { return }
            panel.refreshing = false
            if failure == .storage {
                panel.warning = .storage
            } else if let failure, failure != .superseded, panel.warning == nil {
                panel.warning = .invalid
            }
            if test {
                let accounts = snapshot.groups.filter { $0.id != .claudeFable }.flatMap(\.rows)
                let count = Self.accountCount(accounts.map(\.reading.checkedAt))
                if panel.warning == .storage {
                    panel.currentResult = PanelWarning.storage.message
                } else if panel.warning == .denied && (failure == nil || failure == .accessDenied) {
                    panel.currentResult = "La prueba sigue sin autorizar el acceso."
                } else {
                    panel.currentResult = failure.map(Self.explanation) ?? "Conexión correcta · " + count
                }
            }
            schedule()
        }
    }

    func synchronize(storageFailure: Bool = false) async {
        readSequence += 1
        let sequence = readSequence
        let now = clock()
        do {
            let state = try await engine.loadCachedState(now: now)
            guard sequence > appliedSequence else { return }
            appliedSequence = sequence
            apply(state, at: now)
            if storageFailure && state.settings.accessState == .active {
                updateWidgets(.storageFailure(WidgetReloadDigest(state)), at: now)
            } else {
                updateWidgets(.loaded(WidgetReloadDigest(state)), timing: WidgetTiming(state), at: now)
            }
        } catch {
            guard sequence > appliedSequence else { return }
            appliedSequence = sequence
            snapshot = QuotaSnapshot(readings: [], at: now, interval: 0)
            panel.warning = .storage
            updateWidgets(.storageFailure(nil), at: now)
            schedule()
        }
    }

    private func apply(_ state: RitmoClientEngine.CachedState, at now: Date) {
        let config = state.settings
        if let settings, settings.generation != config.generation {
            let sameServer = settings.origin != nil && settings.origin == config.origin
            let keepSettings = sameServer && panel.page == .settings
            if !sameServer { cancelRefresh() } else { panel.refreshing = false }
            panel.show()
            if keepSettings { panel.showSettings() }
            candidate = nil
            lastRequest = state.evaluation?.receivedAt
        }
        settings = config
        interval = state.interval
        retryAfter = state.retryAfter
        panel.compact = config.menuBarCompact
        panel.showAliases = config.showAliasesInWidgets
        snapshot = state.evaluation ?? QuotaSnapshot(readings: [], at: now, interval: interval)
        if let row = panel.expanded, !snapshot.groups.contains(where: { $0.rows.contains { $0.id == row } }) {
            panel.expanded = nil
        }
        if config.mode == .demo {
            panel.connection = .demo
        } else if let origin = config.origin {
            let address = origin.url.absoluteString
            panel.connection = config.accessState == .revoked ? .revoked(address) : .server(address)
        } else {
            panel.connection = .unconfigured
        }
        if config.accessState == .revoked {
            panel.warning = .denied
        } else if let warning = config.contractWarning {
            panel.warning = warning == .invalidPayload ? .invalid : .incompatible
        } else {
            panel.warning = state.retryAfter == nil ? nil : .offline
        }
        schedule()
    }

    private func updateWidgets(_ updated: WidgetState, timing: WidgetTiming? = nil, at now: Date) {
        // Compare with the last published state. Keeping a deferred timing change
        // pending lets the next tick deliver it without a separate timer.
        let timingDue = timing != widgetTiming && now.timeIntervalSince(lastWidgetReload ?? .distantPast) >= 60
        if widgetState != updated || timingDue {
            if widgetState != nil {
                widgets.reload()
                lastWidgetReload = now
            }
            widgetState = updated
            widgetTiming = timing
        }
    }

    func perform(_ action: PanelAction) async {
        do {
            switch action {
            case .testCandidate:
                await testCandidate()
                return
            case .save:
                guard !panel.testing, let candidate, panel.validation != nil,
                      try ServerOrigin(panel.candidate) == candidate.origin else { return }
                panel.testing = true
                defer { panel.testing = false }
                cancelRefresh()
                try await engine.activate(candidate)
            case .testCurrent:
                refresh(force: true, test: true)
                return
            case .demo:
                cancelRefresh()
                try await engine.switchToDemo()
            case .unlink:
                cancelRefresh()
                try await engine.unlinkServer()
            case .openWeb:
                let current = try await Task.detached { [store] in try store.settings() }.value
                if current.accessState == .active,
                   let origin = current.origin, current.generation == settings?.generation {
                    openURL(origin.url)
                }
                return
            case .compact(let value): try await engine.updatePreferences(compact: value)
            case .aliases(let value): try await engine.updatePreferences(aliases: value)
            case .login(let enabled):
                try await login.setEnabled(enabled)
                readLogin()
                return
            }
            await synchronize()
        } catch {
            if case .login = action {
                readLogin()
                if login.status != .requiresApproval {
                    panel.loginMessage = "No se pudo cambiar el inicio de sesión. Revisa Ajustes del Sistema."
                }
            } else if error as? RitmoClientError == .superseded {
                await synchronize()
                panel.validation = nil
                panel.connectionError = Self.explanation(error)
            } else {
                panel.connectionError = Self.explanation(error)
                panel.warning = .storage
            }
        }
    }

    private func readLogin() {
        panel.loginEnabled = login.status != .disabled
        panel.loginMessage = login.status == .requiresApproval
            ? "Autoriza Ritmo en Ajustes del Sistema → General → Ítems de inicio y extensiones." : nil
    }

    private func testCandidate() async {
        guard !panel.testing else { return }
        let input = panel.candidate
        panel.testing = true
        panel.connectionError = nil
        panel.validation = nil
        candidate = nil
        defer { panel.testing = false }
        do {
            let origin = try ServerOrigin(input)
            guard origin != settings?.origin else {
                panel.connectionError = "Este servidor ya está configurado. Prueba su conexión desde Ajustes."
                return
            }
            let tested = try await engine.prepareConnection(to: origin)
            guard input == panel.candidate else { return }
            candidate = tested
            panel.validation = Self.accountCount(tested.payload.accounts.map(\.checkedAt))
        } catch {
            if input == panel.candidate { panel.connectionError = Self.explanation(error) }
        }
    }

    private static func accountCount(_ samples: [Date?]) -> String {
        let pending = samples.filter { $0 == nil }.count
        let count = samples.count == 1 ? "1 cuenta" : "\(samples.count) cuentas"
        return "\(count) · \(pending) esperando primera lectura"
    }

    private static func explanation(_ error: Error) -> String {
        switch error as? RitmoClientError {
        case .invalidOrigin: "Usa un origen HTTPS con puerto opcional, sin credenciales, rutas, consultas ni fragmentos."
        case .redirectBlocked: "Se bloqueó una redirección. Introduce el origen HTTPS definitivo."
        case .accessDenied: PanelWarning.denied.message
        case .incompatibleVersion: PanelWarning.incompatible.message
        case .invalidPayload, .clientError, .unexpectedResponse: PanelWarning.invalid.message
        case .storage: PanelWarning.storage.message
        case .timeout: "Se agotó el tiempo de espera. Comprueba Tailscale."
        case .superseded: "La configuración ha cambiado. Vuelve a probar la conexión."
        default: PanelWarning.offline.message
        }
    }
}
