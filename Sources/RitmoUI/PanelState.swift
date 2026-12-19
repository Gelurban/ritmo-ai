import Foundation
import Observation
import QuotaCore

public enum PanelConnection: Equatable {
    case unconfigured, demo, server(String), revoked(String)

    public var isActive: Bool {
        if case .server = self { return true }
        return false
    }

    var description: String {
        switch self {
        case .unconfigured: "Sin configurar"
        case .demo: "Modo demostración"
        case .server(let origin), .revoked(let origin): origin
        }
    }
}

public enum PanelWarning: Equatable {
    case denied, offline, incompatible, invalid, storage

    public var message: String {
        switch self {
        case .denied: "Acceso denegado. Comprueba tu identidad de Tailscale"
        case .offline: "Sin conexión. Comprueba que Tailscale esté conectado."
        case .incompatible: "Actualiza Ritmo para compatibilidad con este servidor"
        case .invalid: "Respuesta del servidor no válida"
        case .storage: "No se pudo acceder a los datos locales de Ritmo."
        }
    }

    public var retryTitle: String? {
        switch self {
        case .denied: "Probar conexión"
        case .offline: "Reintentar"
        default: nil
        }
    }

    func label(copy: Date?) -> String {
        guard let copy, self != .denied else { return message }
        return message + "\nCopia local · " + copy.formatted(.dateTime.day().month(.abbreviated)) + " · " + Format.time(copy)
    }
}

public enum PanelAction: Equatable {
    case testCandidate, save, testCurrent, demo, unlink, openWeb
    case compact(Bool), aliases(Bool), login(Bool)
}

@MainActor @Observable
public final class PanelState {
    public enum Page { case summary, settings, guide, connect }
    private var path: [Page] = []
    public var page: Page {
        get { path.last ?? .summary }
        set {
            guard newValue != page else { return }
            focus = nil
            switch newValue {
            case .summary: path.removeAll()
            case .settings: path = [.settings]
            case .guide, .connect: path.append(newValue)
            }
        }
    }
    var focus: PanelFocus?
    public private(set) var highlightedProvider: Provider?
    public var expanded: QuotaRow.ID?
    public var connection: PanelConnection
    public var warning: PanelWarning?
    public var compact: Bool
    public var showAliases = false
    public var loginEnabled = false
    public var loginMessage: String?
    public var containerStatus: String?
    public var candidate = "" {
        didSet {
            if oldValue != candidate { validation = nil; connectionError = nil }
        }
    }
    public var validation: String?
    public var connectionError: String?
    public var currentResult: String?
    public var testing = false
    public var refreshing = false

    public init(compact: Bool = false, connection: PanelConnection = .demo) {
        self.compact = compact
        self.connection = connection
    }

    public func show(row: QuotaRow.ID? = nil, provider: Provider? = nil) {
        highlightedProvider = provider
        page = .summary
        focus = row.map(PanelFocus.row)
        expanded = row
        clearForm()
    }

    public func clearForm() {
        candidate = ""
        validation = nil
        connectionError = nil
        currentResult = nil
    }

    public func showSettings() {
        expanded = nil
        page = .settings
    }

    public func toggle(_ row: QuotaRow.ID) {
        focus = .row(row)
        expanded = expanded == row ? nil : row
    }

    /// Returns false when Escape should close the host.
    public func goBack() -> Bool {
        guard page != .summary || expanded != nil else { return false }
        if page == .guide || path.count > 1 {
            path.removeLast()
            focus = page == .summary ? expanded.map(PanelFocus.row) : nil
            return true
        }
        let previous = expanded
        show()
        focus = previous.map(PanelFocus.row)
        return true
    }
}

enum PanelFocus: Hashable {
    case refresh, connect, retry, settings, row(QuotaRow.ID), web, options
}

extension PanelState {
    public func moveFocus(backwards: Bool, in snapshot: QuotaSnapshot) -> Bool {
        guard let next = nextFocus(after: focus, backwards: backwards, in: snapshot) else { return false }
        focus = next
        return true
    }

    public func activateFocus(in snapshot: QuotaSnapshot, refresh: () -> Void,
                              send: (PanelAction) -> Void) -> Bool {
        guard page == .summary, connection != .unconfigured else { return false }
        switch focus {
        case .row(let id):
            guard snapshot.groups.contains(where: { $0.rows.contains { $0.id == id } }) else { return false }
            toggle(id)
        case .refresh: refresh()
        case .connect: page = .connect
        case .retry:
            if warning == .denied { send(.testCurrent) } else { refresh() }
        case .settings: showSettings()
        case .web: send(.openWeb)
        case .options, nil: return false // The system menu handles its own keyboard events.
        }
        return true
    }

    /// Keep the summary traversable even when macOS skips buttons in the key view loop.
    func nextFocus(after current: PanelFocus?, backwards: Bool, in snapshot: QuotaSnapshot) -> PanelFocus? {
        guard page == .summary, connection != .unconfigured else { return nil }
        var order: [PanelFocus] = []
        if connection.isActive { order.append(.refresh) }
        if connection == .demo { order.append(.connect) }
        if let warning {
            if warning.retryTitle != nil && !refreshing { order.append(.retry) }
            order.append(.settings)
        }
        if warning != .denied {
            order += snapshot.groups.flatMap(\.rows).map { .row($0.id) }
        }
        if connection.isActive { order.append(.web) }
        order.append(.options)
        guard let current, let index = order.firstIndex(of: current) else {
            return backwards ? order.last : order.first
        }
        return order[(index + (backwards ? -1 : 1) + order.count) % order.count]
    }
}
