import Foundation
import QuotaCore
import SwiftUI

extension QuotaGroup {
    var name: String {
        switch self {
        case .claudeWeekly: "Claude"
        case .claudeFable: "Fable"
        case .codexWeekly: "Codex"
        case .antigravityGemini: "Antigravity · Gemini"
        }
    }

    var shortName: String { self == .antigravityGemini ? "Gemini" : name }
}

extension Provider {
    public var tint: Color {
        switch self {
        case .claude: Color(red: 233/255, green: 139/255, blue: 93/255)
        case .codex: Color(red: 124/255, green: 169/255, blue: 1)
        case .antigravity: Color(red: 81/255, green: 206/255, blue: 173/255)
        }
    }
}

extension Color {
    static let base = Color(red: 10/255, green: 11/255, blue: 14/255)
    static let surface = Color(red: 16/255, green: 17/255, blue: 21/255)
    static let muted = Color(white: 0.74)
}

extension Quota.Pace {
    var color: Color {
        switch self {
        case .aheadOfBudget: Color(red: 1, green: 0.67, blue: 0.56)
        case .onBudget: Color(white: 0.86)
        case .belowBudget: Color(red: 0.55, green: 0.87, blue: 0.76)
        case .exhausted: Color(red: 1, green: 0.52, blue: 0.48)
        }
    }
}

enum Format {
    static func percent(_ value: Double) -> String {
        PaceSummary.percent(value)
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                 timeZone: .current, calendar: .current))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        PaceSummary.duration(seconds)
    }

    static func delta(_ points: Double?) -> String {
        PaceSummary.delta(points)
    }
}

extension PaceSummary {
    var delta: String {
        if roundedMarginHidesPace, let pace { return pace.label }
        return Format.delta(points)
    }

    var detailDelta: String {
        guard roundedMarginHidesPace, let points else { return Format.delta(points) }
        let number = abs(points).formatted(.number.precision(.fractionLength(1...10)).locale(Locale(identifier: "es")))
        return (points < 0 ? "−" : "+") + number + " pt"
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
            }
        }
        parts.append("Disponible " + (weekly?.percentage ?? "sin dato"))
        return parts.joined(separator: ". ") + "."
    }
}

extension GroupSummary {
    var missingLabel: String {
        if neverReportedFable { return "sin lectura" }
        return rows.count == 1 && id != .claudeFable ? "Sin lectura" : "Datos parciales"
    }
}

extension QuotaRow {
    func displayAlias(useIndices: Bool) -> String {
        useIndices ? String(accountIndex) : reading.alias
    }

    var unavailableLabel: String { availability.label }

    func localReset(locale: Locale = .autoupdatingCurrent) -> String? {
        reading.quota?.resetsAt?.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))
    }

    var reset: String { secondsLeft.map(Format.duration) ?? "Sin fecha" }

    var prediction: String {
        guard let summary else { return unavailableLabel }
        if summary.remaining == 0 { return "! Agotada" }
        guard summary.ideal != nil else { return secondsLeft == nil ? "Sin fecha" : "Revisar fecha" }
        switch forecast {
        case .remainingAtReset(let fraction): return "≈ \(Format.percent(fraction)) al final"
        case .runsOut(let seconds): return seconds > 0 ? "Duraría ≈ \(Format.duration(seconds))" : "Podría agotarse pronto"
        case nil: return "Inicio de ciclo"
        }
    }

    func spoken(useIndices: Bool = false, locale: Locale = .autoupdatingCurrent,
                frozen: (reference: String, percentage: String)? = nil) -> String {
        let name = reading.group == .claudeFable ? "Claude, Fable" : reading.group.name
        var parts = ["\(name), cuenta \(displayAlias(useIndices: useIndices))"]
        if let frozen {
            parts.append(frozen.reference)
            parts.append(frozen.percentage)
            if let date = reading.checkedAt { parts.append("Lectura " + Format.time(date)) }
        } else if let summary {
            parts.append("\(summary.percentage) disponible")
            if let pace = summary.pace { parts.append(pace.label) }
            parts.append(summary.idealLabel)
            if let secondsLeft {
                let duration = Duration.seconds(secondsLeft).formatted(
                    .units(allowed: [.days, .hours, .minutes], width: .wide).locale(locale)
                )
                parts.append("Se renueva en \(duration)")
            }
            if summary.remaining > 0 { parts.append(prediction) }
        } else {
            parts.append(unavailableLabel)
            if let date = reading.checkedAt { parts.append("Lectura " + Format.time(date)) }
            if let historicalRemaining { parts.append("Anterior " + Format.percent(historicalRemaining)) }
        }
        return parts.joined(separator: ". ") + "."
    }
}
