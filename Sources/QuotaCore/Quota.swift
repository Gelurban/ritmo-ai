import Foundation

/// A provider-reported window. Fractions use the range 0...1.
public struct Quota: Equatable, Sendable {
    public enum Pace: Equatable, Sendable {
        case aheadOfBudget, onBudget, belowBudget, exhausted
    }

    public enum Forecast: Equatable, Sendable {
        case runsOut(inSeconds: TimeInterval)
        case remainingAtReset(Double)
    }

    public let remaining: Double
    public let resetsAt: Date?
    public let duration: TimeInterval
    public let checkedAt: Date

    public init?(remaining: Double, resetsAt: Date?, duration: TimeInterval, checkedAt: Date) {
        guard (0...1).contains(remaining), duration.isFinite, duration > 0 else { return nil }
        self.remaining = remaining
        self.resetsAt = resetsAt
        self.duration = duration
        self.checkedAt = checkedAt
    }

    /// The white marker. Don't infer a new allowance when a reset has passed.
    public func target(at now: Date) -> Double? {
        guard let resetsAt, checkedAt <= now else { return nil }
        let seconds = resetsAt.timeIntervalSince(now)
        guard seconds > 0, seconds <= duration else { return nil }
        return seconds / duration
    }

    public func pace(at now: Date) -> Pace? {
        guard let target = target(at: now) else { return nil }
        if remaining == 0 { return .exhausted }
        if remaining < target - 0.05 { return .aheadOfBudget }
        if remaining > target + 0.05 { return .belowBudget }
        return .onBudget
    }

    /// Estimate from the average spend up to the sample, never extrapolating stale data.
    public func forecast(at now: Date, minimumHistory: TimeInterval = 43_200,
                         maximumAge: TimeInterval = 1_800) -> Forecast? {
        guard target(at: now) != nil, let resetsAt,
              now.timeIntervalSince(checkedAt) <= maximumAge else { return nil }
        if remaining == 0 { return .runsOut(inSeconds: 0) }
        let elapsed = duration - resetsAt.timeIntervalSince(checkedAt)
        guard elapsed > 0, elapsed >= minimumHistory else { return nil }
        let rate = (1 - remaining) / elapsed
        let projected = 1 - rate * duration
        if projected >= 0 { return .remainingAtReset(projected) }
        return .runsOut(inSeconds: max(0, remaining / rate - now.timeIntervalSince(checkedAt)))
    }
}
