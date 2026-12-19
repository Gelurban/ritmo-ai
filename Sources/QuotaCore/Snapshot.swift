import Foundation

// Both Mac targets declare the same scheme. Other clients keep the public links.
private let linkScheme = Bundle.main.object(forInfoDictionaryKey: "RitmoURLScheme") as? String == "ritmo-debug"
    ? "ritmo-debug" : "ritmo"

public enum Provider: String, Codable, CaseIterable, Sendable {
    case claude, codex, antigravity

    public var groupURL: URL { URL(string: "\(linkScheme)://group")!.appendingPathComponent(rawValue) }

    public var weekly: QuotaGroup {
        switch self {
        case .claude: .claudeWeekly
        case .codex: .codexWeekly
        case .antigravity: .antigravityGemini
        }
    }
}

public enum QuotaGroup: CaseIterable, Sendable {
    case claudeWeekly, claudeFable, codexWeekly, antigravityGemini

    public var provider: Provider {
        switch self {
        case .claudeWeekly, .claudeFable: .claude
        case .codexWeekly: .codex
        case .antigravityGemini: .antigravity
        }
    }

    public var key: String {
        switch self {
        case .claudeWeekly, .codexWeekly: "weekly"
        case .claudeFable: "fable"
        case .antigravityGemini: "gemini-weekly"
        }
    }

    public var symbol: String {
        switch self {
        case .claudeWeekly: "✳"
        case .claudeFable: "↳"
        case .codexWeekly: "⌘"
        case .antigravityGemini: "✦"
        }
    }
}

public struct PaceSummary: Sendable {
    public let remaining: Double
    public let ideal: Double?
    /// Round only for display. Remove binary noise in percentage points before resolving ties.
    public static func roundedPoints(_ points: Double) -> Int {
        let cleaned = (points * 1e9).rounded() / 1e9
        return Int(cleaned.rounded(.toNearestOrAwayFromZero))
    }

    public static func percent(_ fraction: Double) -> String {
        fraction > 0 && fraction < 0.01 ? "<1%" : "\(Self.roundedPoints(fraction * 100))%"
    }
    public var percentage: String { Self.percent(remaining) }
    public var roundedMarginHidesPace: Bool {
        guard let points, Self.roundedPoints(abs(points)) == 5 else { return false }
        return pace == .aheadOfBudget || pace == .belowBudget
    }
    public var points: Double? { ideal.map { (remaining - $0) * 100 } }
    public var pace: Quota.Pace? { Quota.pace(remaining: remaining, target: ideal) }
}

public enum ReadingStatus: String, Codable, Sendable {
    case ok, stale, unavailable, unknown
}

/// One expected window. A missing sample still occupies its place in the group.
public struct QuotaReading: Sendable {
    public let accountID: String
    public let alias: String
    public let plan: String?
    public let weight: Double?
    public let group: QuotaGroup
    public let token: String
    public let quota: Quota?
    public let status: ReadingStatus
    public let checkedAt: Date?
    public let knownReset: Date?
    public let bankedResets: BankedResets?
    /// Preserve this flag on an expected window if its latest sample disappears.
    public let hasReported: Bool

    public init(accountID: String, alias: String, group: QuotaGroup, token: String, quota: Quota?,
                previouslyReported: Bool = false, status: ReadingStatus = .ok,
                checkedAt: Date? = nil, knownReset: Date? = nil, bankedResets: BankedResets? = nil,
                plan: String? = nil, weight: Double? = nil) {
        self.accountID = accountID
        self.alias = alias
        self.plan = plan
        self.weight = weight.flatMap { (0.001...1_000_000).contains($0) ? $0 : nil }
        self.group = group
        self.token = token
        self.quota = quota
        self.status = status
        self.checkedAt = quota?.checkedAt ?? checkedAt
        self.knownReset = knownReset
        self.bankedResets = bankedResets
        self.hasReported = previouslyReported || quota != nil || knownReset != nil
    }
}

public enum ReadingAvailability: Sendable, Equatable {
    case available, noReading, awaitingReset, missingReset, stale, unavailable, futureSample, invalidReset

    init(_ reading: QuotaReading, at now: Date, maximumAge: TimeInterval, validBefore: Date?) {
        // Widget entries must not outlive a sample or a cycle before the next possible entry.
        func elapsed(_ deadline: Date) -> Bool {
            deadline <= now || validBefore.map { deadline < $0 } == true
        }
        guard let quota = reading.quota else {
            if let reset = reading.knownReset, elapsed(reset),
               reading.checkedAt.map({ $0 <= reset }) ?? true {
                self = .awaitingReset
            } else {
                self = .noReading
            }
            return
        }
        if let reset = quota.resetsAt, elapsed(reset) { self = .awaitingReset; return }
        guard quota.checkedAt <= now else { self = .futureSample; return }
        switch reading.status {
        case .unavailable, .unknown: self = .unavailable; return
        case .stale: self = .stale; return
        case .ok: break
        }
        if now.timeIntervalSince(quota.checkedAt) > maximumAge ||
            validBefore.map({ quota.checkedAt.addingTimeInterval(maximumAge) < $0 }) == true {
            self = .stale
            return
        }
        guard let reset = quota.resetsAt else { self = .missingReset; return }
        self = reset.timeIntervalSince(now) <= quota.duration ? .available : .invalidReset
    }
}

public struct QuotaRow: Identifiable, Sendable {
    public struct ID: Hashable, Codable, Sendable {
        public init(accountID: String, key: String) {
            self.accountID = accountID
            self.key = key
        }
        public let accountID: String
        public let key: String
    }
    public var id: ID { ID(accountID: reading.accountID, key: reading.group.key) }
    public let reading: QuotaReading
    public let evaluatedAt: Date
    public let bankedResets: BankedResets?
    public let summary: PaceSummary?
    public let secondsLeft: TimeInterval?
    public let forecast: Quota.Forecast?
    /// Historical values never enter the current mean, marker, forecast or alerts.
    public var historicalRemaining: Double? {
        switch availability {
        case .stale, .futureSample, .unavailable: reading.quota?.remaining
        default: nil
        }
    }
    public let availability: ReadingAvailability
    public let accountIndex: Int
    public let serverIndex: Int

    init(_ reading: QuotaReading, accountIndex: Int, serverIndex: Int, at now: Date,
         maximumAge: TimeInterval, validBefore: Date?) {
        self.serverIndex = serverIndex
        self.reading = reading
        evaluatedAt = now
        bankedResets = reading.bankedResets?.active(at: now, validBefore: validBefore)
        self.accountIndex = accountIndex
        availability = ReadingAvailability(reading, at: now, maximumAge: maximumAge, validBefore: validBefore)
        guard let quota = reading.quota, availability == .available || availability == .missingReset else {
            summary = nil
            secondsLeft = nil
            forecast = nil
            return
        }
        summary = PaceSummary(remaining: quota.remaining, ideal: quota.target(at: now))
        secondsLeft = quota.resetsAt?.timeIntervalSince(now)
        forecast = quota.remaining == 0 ? nil : quota.forecast(at: now, maximumAge: maximumAge)
    }
}

public struct GroupSummary: Identifiable, Sendable {
    public let id: QuotaGroup
    public let rows: [QuotaRow]
    public let average: PaceSummary?
    public let weighted: Bool

    public var neverReportedFable: Bool {
        id == .claudeFable && !rows.contains { $0.reading.hasReported }
    }

    init(id: QuotaGroup, rows: [QuotaRow]) {
        self.id = id
        self.rows = rows
        let weights = rows.compactMap { $0.reading.weight }
        weighted = rows.count > 1 && weights.count == rows.count
        let summaries = rows.compactMap(\.summary)
        guard summaries.count == rows.count, !rows.isEmpty else {
            average = nil
            return
        }
        // An unknown weight switches the entire group to equal weights.
        let factors = weighted ? weights : Array(repeating: 1.0, count: rows.count)
        let total = factors.reduce(0, +)
        func mean(_ values: [Double]) -> Double {
            zip(values, factors).reduce(0) { $0 + $1.0 * $1.1 } / total
        }
        let ideals = summaries.compactMap(\.ideal)
        average = PaceSummary(
            remaining: mean(summaries.map(\.remaining)),
            ideal: ideals.count == rows.count ? mean(ideals) : nil
        )
    }
}

public enum QuotaAlert: String, Sendable {
    case exhausted = "!"
    case missing = "?"
    case highSpend = "↘"
}

public struct ProviderSummary: Identifiable, Sendable {
    public let id: Provider
    public let groups: [GroupSummary]
    public var weekly: PaceSummary? { groups.first { $0.id == id.weekly }?.average }

    public var alert: QuotaAlert? {
        let rows = groups.filter { !$0.neverReportedFable }.flatMap(\.rows)
        if rows.contains(where: { $0.summary?.pace == .exhausted }) { return .exhausted }
        if weekly == nil || rows.contains(where: { $0.summary == nil }) { return .missing }
        if rows.contains(where: { $0.summary?.pace == .aheadOfBudget })
            || groups.contains(where: { $0.average?.pace == .aheadOfBudget }) { return .highSpend }
        return nil
    }
}

public enum ContractWarning: Codable, Equatable, Sendable {
    case incompatibleVersion(Int)
    case invalidPayload
}

public struct QuotaSnapshot: Sendable {
    public let contractWarning: ContractWarning?
    public let receivedAt: Date?
    public let date: Date
    public let groups: [GroupSummary]
    public var providers: [ProviderSummary] {
        Provider.allCases.compactMap { provider in
            let related = groups.filter { $0.id.provider == provider }
            return related.isEmpty ? nil : ProviderSummary(id: provider, groups: related)
        }
    }

    public init(readings: [QuotaReading], at now: Date, interval: TimeInterval,
                contractWarning: ContractWarning? = nil, receivedAt: Date? = nil, validBefore: Date? = nil) {
        self.contractWarning = contractWarning
        self.receivedAt = receivedAt
        date = now
        // An omitted Fable window still has a place beside its weekly account.
        var expected = readings
        let fableIDs = Set(readings.filter { $0.group == .claudeFable }.map(\.accountID))
        for weekly in readings where weekly.group == .claudeWeekly && !fableIDs.contains(weekly.accountID) {
            expected.append(QuotaReading(accountID: weekly.accountID, alias: weekly.alias,
                                         group: .claudeFable, token: "", quota: nil,
                                         plan: weekly.plan, weight: weekly.weight))
        }
        let order = Dictionary(readings.enumerated().map { ($0.element.accountID, $0.offset) },
                               uniquingKeysWith: min)
        var indices: [Provider: [String: Int]] = [:]
        groups = QuotaGroup.allCases.compactMap { group in
            var members = expected.filter { $0.group == group }
            if group == .claudeFable, let order = indices[.claude] {
                members.sort { (order[$0.accountID] ?? .max) < (order[$1.accountID] ?? .max) }
            }
            let rows = members.map { reading in
                let provider = group.provider
                let index = indices[provider]?[reading.accountID] ?? (indices[provider]?.count ?? 0) + 1
                indices[provider, default: [:]][reading.accountID] = index
                return QuotaRow(reading, accountIndex: index, serverIndex: order[reading.accountID] ?? .max,
                                at: now, maximumAge: interval * 2, validBefore: validBefore)
            }
            return rows.isEmpty ? nil : GroupSummary(id: group, rows: rows)
        }
    }

    public func provider(for url: URL) -> Provider? {
        groups.first { $0.id.provider.groupURL == url }?.id.provider
    }

    public func rowID(for url: URL) -> QuotaRow.ID? {
        guard url.scheme == linkScheme, url.host == "row", url.port == nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return groups.lazy.flatMap(\.rows).first { $0.url == url }?.id
    }

    public static let summaryURL = URL(string: "\(linkScheme)://summary")!
}

extension QuotaRow {
    public var url: URL {
        let token = reading.token
        guard !token.isEmpty, token.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }) else { return QuotaSnapshot.summaryURL }
        return URL(string: "\(linkScheme)://row")!.appendingPathComponent(token)
    }
}
