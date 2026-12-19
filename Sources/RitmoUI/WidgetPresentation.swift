import Foundation
import QuotaCore
import WidgetKit

/// Only display values and local links reach the timeline. In particular a private
/// entry contains neither account identifiers nor the aliases behind its indices.
public struct WidgetPresentation: Sendable {
    public struct Row: Identifiable, Sendable {
        public let id: Int
        public let name: String
        public let url: URL
        public let spoken: String
        public let summary: PaceSummary?
        public let historical: Bool
        public let detail: String
        public let reset: String?
        public let bankedLabel: String?
        public let bankedUrgent: Bool
        public let difference: String?
        public let percentage: String

        fileprivate init(_ row: QuotaRow, frozen: PaceSummary?, reference: String, useIndices: Bool) {
            id = row.accountIndex
            name = row.displayAlias(useIndices: useIndices)
            url = row.url
            historical = row.historicalRemaining != nil
            summary = row.summary ?? frozen
            percentage = summary?.percentage ?? row.historicalRemaining.map(Format.percent) ?? "—"
            difference = row.summary?.delta
            reset = row.secondsLeft.map(Format.duration)
            // Only the quota can be frozen. Credits always come from the current entry.
            let credits = row.resetPresentation
            bankedLabel = credits?.widgetLabel
            bankedUrgent = credits?.urgent ?? false
            if let date = row.reading.checkedAt, historical {
                let time = Format.time(date)
                detail = frozen == nil ? row.unavailableLabel + " · " + time : "Lectura " + time
            } else {
                detail = row.prediction
            }
            spoken = row.spoken(useIndices: useIndices, frozen: frozen == nil ? nil : (reference, percentage))
        }
    }

    public struct Section: Identifiable, Sendable {
        public let id: QuotaGroup
        public let average: PaceSummary?
        public let historical: Bool
        public let exhausted: Bool
        public let hasBankedResets: Bool
        public let missing: String
        public let rows: [Row]
        public let hidden: Int
        public var more: String? { hidden > 0 ? "+\(hidden) más" : nil }
        public var difference: String? { historical ? nil : average?.delta }
        public var url: URL { id.provider.groupURL }
    }

    public let groups: [Section]
    public let reference: String
    public let warning: String?
    public let url: URL
    public let historical: Bool

    public init(snapshot: QuotaSnapshot, family: WidgetFamily, provider: Provider? = nil,
                useIndices: Bool = true, original: QuotaSnapshot? = nil) {
        url = provider?.groupURL ?? QuotaSnapshot.summaryURL
        warning = snapshot.contractWarning?.label
        let selected = snapshot.groups.filter { provider == nil || $0.id.provider == provider }
        // Select slots across all groups before arranging them under their headers.
        let budget = switch family {
        case .systemLarge: provider == nil ? 7 : 11 - selected.count
        case .systemExtraLarge: provider == nil ? 2 : 8 / max(1, selected.count)
        default: provider == nil ? 0 : 4 - selected.count
        }
        let prior = Dictionary(grouping: original?.groups.flatMap(\.rows) ?? [], by: \.id)
        func frozenSummary(_ row: QuotaRow) -> PaceSummary? {
            guard row.availability == .stale, let old = prior[row.id]?.first,
                  old.reading.quota == row.reading.quota else { return nil }
            return old.summary
        }

        let rows = selected.flatMap(\.rows)
        // A server-side status on one account is not a frozen timeline.
        historical = rows.contains {
            $0.availability == .stale && ($0.reading.status == .ok || frozenSummary($0) != nil)
        } || snapshot.contractWarning != nil
        let time = Format.time(original?.date ?? snapshot.receivedAt ?? snapshot.date)
        let historyLabel = "Resumen de las " + time
        if historical {
            reference = historyLabel
        } else if snapshot.receivedAt == nil && original == nil {
            reference = "Demo · " + time
        } else {
            reference = time
        }

        let skipFable = selected.contains(where: \.neverReportedFable)
        func key(_ row: QuotaRow) -> (Int, Double, Int) {
            let summary = row.summary ?? frozenSummary(row)
            let priority = if skipFable && row.reading.group == .claudeFable { 3 }
                else if summary?.pace == .exhausted { 0 }
                else if summary == nil { 1 }
                else { 2 }
            return (priority, summary?.points ?? .infinity, row.serverIndex)
        }
        let ranked = rows.sorted { key($0) < key($1) }
        let allocated = Dictionary(grouping: ranked.prefix(budget), by: { $0.reading.group })
        groups = selected.map { group in
            let base = original?.groups.first { $0.id == group.id }
            let unchanged = base.map { old in
                old.rows.count == group.rows.count && zip(old.rows, group.rows).allSatisfy {
                    $0.id == $1.id && $0.reading.quota == $1.reading.quota && $0.reading.weight == $1.reading.weight
                }
            } ?? false
            let historical = group.rows.contains { $0.historicalRemaining != nil }
            // A reset, a missing sample or a retention boundary invalidates the entire old mean.
            let canFreeze = unchanged && historical && group.rows.allSatisfy {
                $0.summary != nil || $0.availability == .stale
            }
            let visible = family == .systemExtraLarge
                ? Array(ranked.lazy.filter { $0.reading.group == group.id }.prefix(budget))
                : allocated[group.id] ?? []
            let rows = visible.map {
                Row($0, frozen: frozenSummary($0), reference: historyLabel, useIndices: useIndices)
            }
            let waiting = group.rows.contains { $0.availability == .awaitingReset }
            return Section(id: group.id, average: group.average ?? (canFreeze ? base?.average : nil),
                           historical: historical, exhausted: group.rows.contains { $0.summary?.pace == .exhausted },
                           hasBankedResets: group.rows.contains { $0.bankedResets != nil },
                           missing: waiting ? ReadingAvailability.awaitingReset.label : group.missingLabel,
                           rows: rows, hidden: budget == 0 ? 0 : group.rows.count - rows.count)
        }
    }
}
