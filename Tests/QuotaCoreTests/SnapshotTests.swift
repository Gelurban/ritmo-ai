import Foundation
import Testing
import QuotaCore

@Test func bankedResetsExpireIndividuallyAndPreserveUnknownDates() {
    let now = DemoFixture.reference
    let first = now.addingTimeInterval(48 * 3600)
    let second = first.addingTimeInterval(60)
    let credits = BankedResets(availableCount: 2, expirations: [second, first])
    #expect(credits.nextExpiration == first)
    #expect(!credits.isExpiringSoon(at: now.addingTimeInterval(-1)))
    #expect(credits.isExpiringSoon(at: now))
    #expect(credits.active(at: first.addingTimeInterval(-1)) == credits)
    #expect(credits.active(at: first) == BankedResets(availableCount: 1, expirations: [second]))
    #expect(credits.expiresIn(at: first) == 60)
    #expect(credits.active(at: second) == nil)
    #expect(!credits.isExpiringSoon(at: second))
    let partial = BankedResets(availableCount: 3, expirations: [first, first])
    #expect(partial.active(at: first) == BankedResets(availableCount: 1))
    #expect(partial.expiresIn(at: first) == nil)
    #expect(!partial.isExpiringSoon(at: first))
}

@Test func providerHelpIncludesOnlyActiveResetsWithoutChangingAlerts() {
    let now = DemoFixture.reference
    let expiration = now.addingTimeInterval(120)
    let reading = QuotaReading(accountID: "a", alias: "Personal", group: .codexWeekly, token: "a",
                               quota: Quota(remaining: 0, resetsAt: nil, duration: 600, checkedAt: now),
                               bankedResets: BankedResets(availableCount: 1, expirations: [expiration]))
    func provider(at date: Date) -> ProviderSummary {
        QuotaSnapshot(readings: [reading], at: date, interval: 300).providers[0]
    }
    let live = provider(at: now)
    #expect(live.alert == .exhausted)
    #expect(live.help.contains("Codex Personal tiene 1 reinicio guardado. Caduca en 2 minutos"))
    #expect(provider(at: now.addingTimeInterval(1)).help.contains("Caduca en 1 minuto."))
    #expect(provider(at: now.addingTimeInterval(61)).help.contains("Caduca en menos de un minuto."))
    #expect(live.help(useIndices: true).contains("Codex 1 tiene 1 reinicio guardado"))
    #expect(!live.help(useIndices: true).contains("Personal"))
    #expect(!provider(at: expiration).help.contains("guardado"))
}

@Test func demoUsesIndependentCycles() throws {
    let demo = DemoFixture.snapshot
    let time = Calendar.current.dateComponents([.hour, .minute], from: demo.date)
    #expect(time.hour == 9 && time.minute == 30)
    #expect(Set(DemoFixture.readings.map(\.accountID)).count == 5)
    let rows = demo.groups.flatMap(\.rows)
    #expect(Set(rows.map(\.id)).count == 7)
    #expect(rows.map(\.summary?.remaining) == [0.46, 0.8, 0, 0.98, 0.2, 0.54, 0.61])
    #expect(rows.map(\.summary?.ideal) == [0.25, 0.75, 0.25, 0.75, 0.25, 0.75, 0.5])
    #expect(demo.groups.map(\.id) == QuotaGroup.allCases)
    let means = demo.groups.compactMap(\.average)
    #expect(means.map(\.remaining) == [0.63, 0.49, 0.37, 0.61])
    #expect(means.allSatisfy { $0.ideal == 0.5 })
    #expect(means.compactMap { $0.points?.rounded() } == [13, -1, -13, 11])
    #expect(means.map(\.pace) == [.belowBudget, .onBudget, .aheadOfBudget, .belowBudget])
    #expect(demo.providers.map(\.alert) == [.exhausted, .highSpend, nil])
    #expect(demo.groups.last?.rows.count == 1)
}

@Test func alertsRespectAgeAndPartialGroups() {
    let now = DemoFixture.reference
    func provider(_ first: Double, age: Double, second: Double?) -> ProviderSummary {
        let readings = DemoFixture.readings.prefix(2).enumerated().map { index, sample in
            let value: Double? = index == 0 ? first : second
            return QuotaReading(accountID: sample.accountID, alias: sample.alias, group: sample.group,
                                token: sample.token, quota: value.flatMap {
                Quota(remaining: $0, resetsAt: now.addingTimeInterval(4000), duration: 8000,
                      checkedAt: now.addingTimeInterval(index == 0 ? -age : 0))
            }, previouslyReported: true)
        }
        return QuotaSnapshot(readings: readings, at: now, interval: 300).providers[0]
    }
    #expect(provider(0, age: 600, second: nil).alert == .exhausted)
    #expect(provider(0, age: 601, second: 0.1).alert == .missing)
    #expect(provider(0, age: -1, second: 0.1).alert == .missing)
    #expect(provider(0, age: 601, second: 0).alert == .exhausted)
    #expect(provider(0.1, age: 0, second: nil).alert == .missing)
    #expect(provider(0.9, age: 0, second: 0.1).alert == .highSpend)
    let partial = QuotaSnapshot(readings: DemoFixture.readings + [
        QuotaReading(accountID: "other", alias: "C", group: .claudeWeekly, token: "other", quota: nil)
    ], at: now, interval: 300)
    #expect(partial.groups[0].average == nil)
}

@Test func exactPaceBoundaries() {
    func pace(_ remaining: Double, _ ideal: Double) -> Quota.Pace? {
        let now = DemoFixture.reference
        return Quota(remaining: remaining, resetsAt: now.addingTimeInterval(ideal * 100),
                     duration: 100, checkedAt: now)?.pace(at: now)
    }
    #expect(pace(0.35, 0.4) == .onBudget)
    #expect(pace(0.4, 0.35) == .onBudget)
    #expect(pace(0.3499, 0.4) == .aheadOfBudget)
    #expect(pace(0.4001, 0.35) == .belowBudget)
}

@Test func availabilitySeparatesMissingDatesFromObsoleteValues() {
    let now = DemoFixture.reference
    func row(age: Double = 0, reset: Double?) -> QuotaRow {
        let q = Quota(remaining: 0, resetsAt: reset.map { now.addingTimeInterval($0) },
                      duration: 900, checkedAt: now.addingTimeInterval(-age))
        let reading = QuotaReading(accountID: "a", alias: "A", group: .codexWeekly, token: "a", quota: q)
        return QuotaSnapshot(readings: [reading], at: now, interval: 300).groups[0].rows[0]
    }
    #expect(row(reset: 900).availability == .available)
    #expect(row(reset: nil).availability == .missingReset)
    #expect(row(reset: nil).summary?.pace == .exhausted)
    #expect(row(reset: 901).availability == .invalidReset)
    #expect(row(reset: 0).availability == .awaitingReset)
    #expect(row(age: 601, reset: 100).availability == .stale)
    #expect(row(age: -1, reset: 100).availability == .futureSample)
}

@Test func fableRequiresEvidenceForAnAlert() {
    let weekly = DemoFixture.readings.filter { $0.group == .claudeWeekly }
    func provider(_ extras: [QuotaReading]) -> ProviderSummary {
        QuotaSnapshot(readings: weekly + extras, at: DemoFixture.reference, interval: 300).providers[0]
    }
    let absent = provider([])
    #expect(absent.alert == nil)
    #expect(absent.groups[1].neverReportedFable)
    #expect(absent.groups[1].rows.map(\.availability) == [.noReading, .noReading])
    let lost = QuotaReading(accountID: weekly[0].accountID, alias: "A", group: .claudeFable,
                            token: "lost", quota: nil, previouslyReported: true)
    #expect(provider([lost]).alert == .missing)
    let partial = provider([DemoFixture.readings[3]])
    #expect(partial.alert == .missing)
    #expect(partial.groups[1].average == nil)
}

@Test func malformedTokensCannotCreateRowLinks() {
    for token in ["", "/", "a/b", "..", "%2F", "a?", "a#b", "ñ", "a b"] {
        let reading = QuotaReading(accountID: "a", alias: "A", group: .codexWeekly, token: token, quota: nil)
        let snapshot = QuotaSnapshot(readings: [reading], at: DemoFixture.reference, interval: 300)
        let link = snapshot.groups[0].rows[0].url
        #expect(link == QuotaSnapshot.summaryURL)
        #expect(snapshot.rowID(for: link) == nil)
    }
}

@Test func validOpaqueTokenAndInvalidInputPaths() throws {
    let reading = QuotaReading(accountID: "a", alias: "A", group: .codexWeekly, token: "A_0-z", quota: nil)
    let snapshot = QuotaSnapshot(readings: [reading], at: DemoFixture.reference, interval: 300)
    let row = snapshot.groups[0].rows[0]
    #expect(snapshot.rowID(for: row.url) == row.id)
    for path in ["A_0-z/", "A_0-z%2F", "A_0-z/extra", "A_0-z?x", "A_0-z#x"] {
        let url = try #require(URL(string: "ritmo://row/" + path))
        #expect(snapshot.rowID(for: url) == nil)
    }
}
