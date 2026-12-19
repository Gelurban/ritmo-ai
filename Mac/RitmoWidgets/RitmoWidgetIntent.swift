import AppIntents
import QuotaCore

enum WidgetProviderFilter: String, AppEnum {
    case all, claude, codex, antigravity

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Proveedor"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .all: "Todas", .claude: "Claude", .codex: "Codex", .antigravity: "Antigravity"
    ]

    var provider: Provider? { Provider(rawValue: rawValue) }
}

struct RitmoWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Cuotas de Ritmo"
    static let description = IntentDescription("Elige las cuentas que quieres ver en este widget.")

    @Parameter(title: "Proveedor", default: .all)
    var filter: WidgetProviderFilter
}
