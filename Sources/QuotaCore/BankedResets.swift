import Foundation

/// A provider may report more available resets than known expiration dates.
public struct BankedResets: Equatable, Hashable, Codable, Sendable {
    public let availableCount: Int
    public let expirations: [Date]

    public init(availableCount: Int, expirations: [Date] = []) {
        self.availableCount = max(0, availableCount)
        self.expirations = Array(expirations.sorted().prefix(self.availableCount))
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let count = try fields.decode(Int.self, forKey: .availableCount)
        let dates = try fields.decodeIfPresent([Date].self, forKey: .expirations) ?? []
        guard count >= dates.count else {
            throw DecodingError.dataCorruptedError(forKey: .availableCount, in: fields,
                                                    debugDescription: "Invalid reset count")
        }
        self.init(availableCount: count, expirations: dates)
    }

    public var nextExpiration: Date? { expirations.first }

    public func active(at now: Date) -> Self? {
        active(at: now, validBefore: nil)
    }

    // Widget entries cover a half-open interval. A date at its upper bound
    // remains visible until the next entry, even for a frozen quota.
    func active(at now: Date, validBefore: Date?) -> Self? {
        let remaining = expirations.drop { date in
            date <= now || validBefore.map { date < $0 } == true
        }
        let count = availableCount - (expirations.count - remaining.count)
        guard count > 0 else { return nil }
        if count == availableCount { return self }
        return Self(availableCount: count, expirations: Array(remaining))
    }

    public func expiresIn(at now: Date) -> TimeInterval? {
        active(at: now)?.nextExpiration?.timeIntervalSince(now)
    }

    public func isExpiringSoon(at now: Date, threshold: TimeInterval = 48 * 3600) -> Bool {
        expiresIn(at: now).map { $0 <= threshold } ?? false
    }
}
