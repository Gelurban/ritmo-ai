import Foundation

public enum DemoFixture {
    public static let reference = Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2027, month: 1, day: 11, hour: 9, minute: 30)
    )!

    public static let readings: [QuotaReading] = [
        row("claude-a", "A", .claudeWeekly, "d01", 46, 42),
        row("claude-a", "A", .claudeFable, "d02", 0, 42),
        row("claude-b", "B", .claudeWeekly, "d03", 80, 126),
        row("claude-b", "B", .claudeFable, "d04", 98, 126),
        row("codex-r", "R", .codexWeekly, "d05", 20, 42),
        row("codex-b", "B", .codexWeekly, "d06", 54, 126),
        row("agy-v", "V", .antigravityGemini, "d07", 61, 84),
    ]

    public static let snapshot = QuotaSnapshot(readings: readings, at: reference, interval: 300)

    private static func row(_ id: String, _ alias: String, _ group: QuotaGroup, _ token: String,
                            _ percent: Double, _ hours: Double) -> QuotaReading {
        let quota = Quota(remaining: percent / 100, resetsAt: reference.addingTimeInterval(hours * 3600),
                          duration: 168 * 3600, checkedAt: reference)
        return QuotaReading(accountID: id, alias: alias, group: group, token: token, quota: quota)
    }
}
