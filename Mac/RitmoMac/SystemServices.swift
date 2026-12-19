import AppKit
import ServiceManagement
import WidgetKit
import QuotaCore
import RitmoClient

enum LoginStatus { case disabled, enabled, requiresApproval }

@MainActor protocol LoginItemControlling {
    var status: LoginStatus { get }
    func setEnabled(_ enabled: Bool) async throws
}

struct LoginItem: LoginItemControlling {
    var status: LoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }

    func setEnabled(_ enabled: Bool) async throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try await SMAppService.mainApp.unregister()
        }
    }
}

@MainActor protocol WidgetReloader {
    func reload()
}

struct SystemWidgets: WidgetReloader {
    func reload() { WidgetCenter.shared.reloadTimelines(ofKind: "RitmoSemanal") }
}

/// Exclude receipt and sample timestamps, moving targets, and countdowns.
struct WidgetReloadDigest: Equatable {
    private struct Row: Equatable {
        let id: RowKey
        let group: QuotaGroup
        let alias: String?
        let availability: ReadingAvailability
        let reported: Bool
        let remaining: Double?
        let weight: Double?
        let status: ReadingStatus
        let reset: Date?
        let bankedResets: BankedResets?

        init(_ row: QuotaRow, showAlias: Bool) {
            let reading = row.reading
            id = row.id
            group = reading.group
            alias = showAlias ? reading.alias : nil
            availability = row.availability
            reported = reading.hasReported
            remaining = reading.quota?.remaining
            weight = reading.weight
            status = reading.status
            reset = reading.quota?.resetsAt ?? reading.knownReset
            bankedResets = row.bankedResets
        }
    }

    private let origin: ServerOrigin?
    private let generation: UInt64
    private let access: AccessState
    private let mode: Mode
    private let aliases: Bool
    private let warning: ContractWarning?
    private let offline: Bool
    private let order: [String]
    private let rows: [Row]

    init(_ state: RitmoClientEngine.CachedState) {
        origin = state.settings.origin
        generation = state.settings.generation
        access = state.settings.accessState
        mode = state.settings.mode
        let visible = state.settings.mode == .live && state.settings.showAliasesInWidgets
        aliases = visible
        offline = state.retryAfter != nil
        warning = state.settings.contractWarning
        order = state.accountOrder
        rows = state.evaluation?.groups.flatMap(\.rows).map { Row($0, showAlias: visible) } ?? []
    }
}

/// Timing metadata alone can wait for the next local tick. Resets and changes
/// to the actual readings are part of WidgetReloadDigest and take precedence.
struct WidgetTiming: Equatable {
    let interval: TimeInterval
    let durations: [TimeInterval?]

    init(_ state: RitmoClientEngine.CachedState) {
        interval = state.interval
        durations = state.evaluation?.groups.flatMap(\.rows).map { $0.reading.quota?.duration } ?? []
    }
}
