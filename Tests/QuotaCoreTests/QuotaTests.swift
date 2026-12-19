import Foundation
import Testing
@testable import QuotaCore

private let now = Date(timeIntervalSince1970: 1_700_000_000)
private let hour: TimeInterval = 3_600
private let week = 168 * hour

private func quota(_ fraction: Double, hoursLeft: Double = 84) throws -> Quota {
    try #require(Quota(remaining: fraction, resetsAt: now.addingTimeInterval(hoursLeft * hour),
                       duration: week, checkedAt: now))
}

@Test func eachWindowHasItsOwnMarker() throws {
    #expect(try quota(0.5).target(at: now) == 0.5)
    #expect(try quota(0.5, hoursLeft: 42).target(at: now) == 0.25)
    #expect(try quota(0.45).pace(at: now) == .onBudget)
    #expect(try quota(0.55).pace(at: now) == .onBudget)
    #expect(try quota(0.4).pace(at: now) == .aheadOfBudget)
    #expect(try quota(0.6).pace(at: now) == .belowBudget)
}

@Test func estimateUsesTheSampleTime() throws {
    let fast = try quota(0.25)
    #expect(fast.forecast(at: now) == .runsOut(inSeconds: 28 * hour))
    #expect(fast.forecast(at: now.addingTimeInterval(60)) == .runsOut(inSeconds: 28 * hour - 60))
    #expect(try quota(0.75).forecast(at: now) == .remainingAtReset(0.5))
    #expect(try quota(1).forecast(at: now) == .remainingAtReset(1))
    #expect(try quota(0).pace(at: now) == .exhausted)
    #expect(try quota(0).forecast(at: now) == .runsOut(inSeconds: 0))
}

@Test func incompleteExpiredAndStaleSamples() throws {
    let missing = try #require(Quota(remaining: 1, resetsAt: nil, duration: week, checkedAt: now))
    #expect(missing.target(at: now) == nil)
    #expect(missing.forecast(at: now) == nil)
    #expect(try quota(0.75, hoursLeft: 167).forecast(at: now) == nil)
    #expect(try quota(0.5).forecast(at: now.addingTimeInterval(hour)) == nil)
    #expect(try quota(0.5, hoursLeft: 0).target(at: now) == nil)
    #expect(Quota(remaining: .nan, resetsAt: nil, duration: week, checkedAt: now) == nil)
    #expect(Quota(remaining: -1, resetsAt: nil, duration: week, checkedAt: now) == nil)
}

@Test func exhaustedWithoutKnownReset() throws {
    let zero = try #require(Quota(remaining: 0, resetsAt: nil, duration: week, checkedAt: now))
    #expect(zero.pace(at: now) == .exhausted)
    #expect(zero.pace(at: now.addingTimeInterval(-1)) == nil)
    #expect(try quota(0, hoursLeft: 0).pace(at: now) == nil)
    #expect(try quota(0, hoursLeft: 169).pace(at: now) == nil)
    #expect(try quota(0, hoursLeft: 168).pace(at: now) == .exhausted)
}
