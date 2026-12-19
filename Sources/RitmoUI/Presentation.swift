import Foundation
import QuotaCore
import SwiftUI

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

extension GroupSummary {
    var missingLabel: String {
        if neverReportedFable { return "sin lectura" }
        return rows.count == 1 && id != .claudeFable ? "Sin lectura" : "Datos parciales"
    }
}

/// Dates have already been filtered for this row's evaluation time and widget interval.
struct BankedResetPresentation {
    let resets: BankedResets
    let now: Date
    let historical: Bool

    var urgent: Bool { !historical && resets.isExpiringSoon(at: now) }

    private var seconds: TimeInterval? {
        historical ? nil : resets.nextExpiration?.timeIntervalSince(now)
    }

    private func duration(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "<1min" : Format.duration(seconds)
    }

    var panelLabel: String {
        let single = resets.availableCount == 1
        let count = single ? "↻ +1 guardado" : "↻ +\(resets.availableCount) guardados"
        if historical, let next = resets.nextExpiration {
            return count + (single ? " · caduca el " : " · próximo el ") + localDate(next, locale: .autoupdatingCurrent)
        }
        guard let seconds else { return count }
        return count + (single ? " · caduca en " : " · próximo en ") + duration(seconds)
    }

    var widgetLabel: String {
        let count = "+\(resets.availableCount)"
        guard let seconds else { return count }
        let time = switch seconds {
        case ..<60: "<1m"
        case ..<3_600: "\(Int(seconds / 60))m"
        case ..<86_400: "\(Int(seconds / 3_600))h"
        default: "\(Int(seconds / 86_400))d"
        }
        return count + " · " + time
    }

    var total: String {
        resets.availableCount == 1 ? "1 disponible" : "\(resets.availableCount) disponibles"
    }

    private func localDate(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().second().locale(locale))
    }

    func details(locale: Locale = .autoupdatingCurrent) -> [String] {
        var lines = resets.expirations.map { date in
            let local = localDate(date, locale: locale)
            return historical ? local : "Caduca en \(duration(date.timeIntervalSince(now))) · \(local)"
        }
        let unknown = resets.availableCount - lines.count
        if unknown > 0 {
            if lines.isEmpty {
                lines.append("Sin fecha de caducidad conocida")
            } else {
                let word = unknown == 1 ? "reinicio" : "reinicios"
                lines.append("\(unknown) \(word) sin fecha de caducidad conocida")
            }
        }
        return lines
    }

    func spoken(locale: Locale) -> String {
        guard historical, let next = resets.nextExpiration else { return resets.label(at: now) }
        let prefix = resets.availableCount == 1 ? ". Caduca el " : ". El próximo caduca el "
        return resets.countLabel + prefix + localDate(next, locale: locale)
    }
}

extension QuotaRow {
    var planLabel: String? {
        let weight = reading.weight.map {
            "Peso " + $0.formatted(.number.precision(.significantDigits(1...12)).locale(Locale(identifier: "es"))) + "×"
        }
        let parts = [reading.plan, weight].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var resetPresentation: BankedResetPresentation? {
        bankedResets.map { BankedResetPresentation(resets: $0, now: evaluatedAt, historical: summary == nil) }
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
        if let resetPresentation { parts.append(resetPresentation.spoken(locale: locale)) }
        return parts.joined(separator: ". ") + "."
    }
}
