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
