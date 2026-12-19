import Foundation

extension Quota.Pace {
    public var label: String {
        switch self {
        case .aheadOfBudget: "Gasto alto"
        case .onBudget: "A ritmo"
        case .belowBudget: "Con margen"
        case .exhausted: "Agotada"
        }
    }
}

extension ReadingAvailability {
    public var label: String {
        switch self {
        case .awaitingReset: "Esperando renovación"
        case .futureSample: "Lectura futura"
        case .stale: "Lectura caducada"
        case .unavailable: "No disponible"
        case .invalidReset: "Revisar fecha"
        case .noReading: "Sin lectura"
        case .missingReset: "Sin fecha de reinicio"
        case .available: "Disponible"
        }
    }
}

extension PaceSummary {
    public static func duration(_ seconds: Double) -> String {
        let minutes = max(0, Int(seconds / 60))
        let hours = minutes / 60
        if hours >= 24 { return "\(hours / 24)d \(hours % 24)h" }
        return hours > 0 ? "\(hours)h \(minutes % 60)min" : "\(minutes)min"
    }

    public static func delta(_ points: Double?) -> String {
        guard let points else { return "—" }
        let value = roundedPoints(points)
        return (value > 0 ? "+" : value < 0 ? "−" : "") + "\(abs(value)) pt"
    }

    public var idealLabel: String { ideal.map { "Ideal " + Self.percent($0) } ?? "Sin ideal" }
}

extension ContractWarning {
    public var label: String {
        switch self {
        case .incompatibleVersion: "Versión incompatible. Actualiza Ritmo."
        case .invalidPayload: "Respuesta inválida. Revisa el servidor."
        }
    }
}

extension QuotaGroup {
    public var name: String {
        switch self {
        case .claudeWeekly: "Claude"
        case .claudeFable: "Fable"
        case .codexWeekly: "Codex"
        case .antigravityGemini: "Antigravity · Gemini"
        }
    }

    public var shortName: String { self == .antigravityGemini ? "Gemini" : name }
}

extension QuotaRow {
    public func displayAlias(useIndices: Bool) -> String {
        useIndices ? String(accountIndex) : reading.alias
    }
}

extension ProviderSummary {
    public var help: String { help(useIndices: false) }

    public func help(useIndices: Bool) -> String {
        let name = id.weekly.shortName
        let state = weekly?.pace?.label.lowercased() ?? "sin ritmo"
        var parts = ["\(name) semanal \(state)"]
        for group in groups where !group.neverReportedFable {
            if group.id != id.weekly, group.average?.pace == .aheadOfBudget {
                parts.append("\(group.id.name) con gasto alto")
            }
            for row in group.rows {
                let account = "\(group.id.shortName) \(row.displayAlias(useIndices: useIndices))"
                if row.summary == nil { parts.append(account + " sin lectura vigente") }
                if row.summary?.pace == .exhausted { parts.append(account + " agotada") }
                if row.summary?.pace == .aheadOfBudget { parts.append(account + " con gasto alto") }
                if row.summary != nil, let resets = row.bankedResets {
                    parts.append(account + " tiene " + resets.label(at: row.evaluatedAt))
                }
            }
        }
        parts.append("Disponible " + (weekly?.percentage ?? "sin dato"))
        return parts.joined(separator: ". ") + "."
    }
}

extension BankedResets {
    public var countLabel: String {
        availableCount == 1 ? "1 reinicio guardado" : "\(availableCount) reinicios guardados"
    }

    public func label(at now: Date) -> String {
        guard let seconds = expiresIn(at: now) else { return countLabel }
        let duration = seconds < 60 ? "menos de un minuto" : Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, fractionalPart: .hide(rounded: .down))
                .locale(Locale(identifier: "es"))
        )
        return countLabel + (availableCount == 1 ? ". Caduca en " : ". El próximo caduca en ") + duration
    }
}
