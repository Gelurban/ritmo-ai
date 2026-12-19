import Foundation
import QuotaCore
import Testing
import WidgetKit
@testable import RitmoUI

private func snapshot(count: Int) -> QuotaSnapshot {
    let now = DemoFixture.reference
    let readings = (0..<count).map { index -> QuotaReading in
        let amount = index == 4 ? 0.0 : index == 3 ? 0.2 : 0.7
        let quota = Quota(remaining: amount, resetsAt: now.addingTimeInterval(500),
                          duration: 1_000, checkedAt: now)
        return QuotaReading(accountID: String(index), alias: "Alias largo de prueba", group: .codexWeekly,
                            token: "local-\(index)", quota: quota, status: index == 2 ? .stale : .ok)
    }
    return QuotaSnapshot(readings: readings, at: now, interval: 300)
}

@Test func widgetPriorityCapacityAndGroupLinks() throws {
    for count in [6, 20] {
        let input = snapshot(count: count)
        let order = [5, 3, 4, 1, 2, 6] + Array(7..<max(7, count + 1))
        #expect(input.groups[0].rows.map(\.accountIndex) == Array(1...count))
        for (family, limit, filteredLimit) in [(WidgetFamily.systemLarge, 7, 10), (.systemExtraLarge, 2, 8)] {
            for filtered in [false, true] {
                let content = WidgetPresentation(snapshot: input, family: family, provider: filtered ? .codex : nil)
                let group = try #require(content.groups.first)
                let cap = filtered ? filteredLimit : limit
                #expect(group.rows.map(\.id) == Array(order.prefix(cap)))
                #expect(group.rows.allSatisfy { !$0.spoken.contains("Alias") && $0.name == String($0.id) })
                #expect(group.more == (count > cap ? "+\(count - cap) más" : nil))
                #expect(group.url.absoluteString == "ritmo://group/codex")
                #expect(content.url == (filtered ? group.url : QuotaSnapshot.summaryURL))
                #expect(group.exhausted && group.average == nil)
            }
        }
    }
}

@Test func fullMeanAndGlobalBudgetSurviveClipping() throws {
    let now = DemoFixture.reference
    let extra = (0..<20).map { index in
        QuotaReading(accountID: "extra-\(index)", alias: "E", group: .codexWeekly, token: "e\(index)",
                     quota: Quota(remaining: index == 19 ? 0 : 1, resetsAt: now.addingTimeInterval(100),
                                  duration: 1_000, checkedAt: now))
    }
    let input = QuotaSnapshot(readings: DemoFixture.readings + extra, at: now, interval: 300)
    let large = WidgetPresentation(snapshot: input, family: .systemLarge)
    #expect(large.groups.flatMap(\.rows).count == 7)
    let codex = large.groups[2]
    #expect(codex.rows.first?.id == 22)
    #expect(codex.hidden == 22 - codex.rows.count)
    let mean = try #require(codex.average)
    #expect(abs(mean.remaining - (19.74 / 22)) < 1e-10)
    #expect(large.groups[1].rows.first?.name == "1")
    let medium = WidgetPresentation(snapshot: input, family: .systemMedium)
    #expect(medium.groups.count == 4 && medium.groups.flatMap(\.rows).isEmpty)
    #expect(medium.groups[2].average?.remaining == mean.remaining)
    let filtered = WidgetPresentation(snapshot: input, family: .systemMedium, provider: .codex)
    #expect(filtered.groups.count == 1 && filtered.groups[0].rows.count == 3)
}

@Test func weeklyAndFableKeepPrivateNamesEvenWhenSortedDifferently() throws {
    for indices in [true, false] {
        let widget = WidgetPresentation(snapshot: DemoFixture.snapshot, family: .systemExtraLarge,
                                        provider: .claude, useIndices: indices)
        #expect(widget.groups.map(\.id) == [.claudeWeekly, .claudeFable])
        for group in widget.groups {
            let first = try #require(group.rows.first { $0.id == 1 })
            let name = indices ? "1" : "A"
            #expect(first.name == name && first.spoken.contains("cuenta " + name + "."))
            #expect(first.spoken.contains("cuenta A.") == !indices)
        }
    }
}

@Test @MainActor func guidePreservesDetailAndLostFocusDoesNotActivate() {
    let state = PanelState()
    let row = DemoFixture.snapshot.groups[0].rows[0]
    state.toggle(row.id)
    state.page = .guide
    #expect(state.goBack() && state.page == .summary && state.expanded == row.id)
    #expect(state.goBack() && state.expanded == nil)
    state.focus = nil
    #expect(!state.activateFocus(in: DemoFixture.snapshot, refresh: {}, send: { _ in }))
    #expect(state.expanded == nil)
}

@Test func neverReportedFableDoesNotDisplaceRealQuotas() {
    let now = DemoFixture.reference
    let groups: [QuotaGroup] = [.claudeWeekly, .claudeWeekly, .claudeWeekly, .codexWeekly,
                                .codexWeekly, .codexWeekly, .antigravityGemini]
    let readings = groups.enumerated().map { index, group in
        QuotaReading(accountID: String(index), alias: "Alias", group: group, token: "local-\(index)",
                     quota: Quota(remaining: Double(8 - index) / 10, resetsAt: now.addingTimeInterval(500),
                                  duration: 1_000, checkedAt: now))
    }
    let input = QuotaSnapshot(readings: readings, at: now, interval: 300)
    let widget = WidgetPresentation(snapshot: input, family: .systemLarge)
    #expect(widget.groups.map { $0.rows.count } == [3, 0, 3, 1])
    #expect(widget.groups[1].more == "+3 más")
    #expect(widget.groups[2].rows.map(\.id) == [3, 2, 1])
    #expect(widget.groups[3].rows.first?.percentage == "20%")
}

@Test func serverAccountStatusDoesNotFreezeLiveHeader() {
    let now = DemoFixture.reference
    for status in [ReadingStatus.stale, .unavailable] {
        let row = QuotaReading(accountID: "test", alias: "Alias", group: .codexWeekly, token: "local",
                               quota: DemoFixture.readings[0].quota, status: status)
        let input = QuotaSnapshot(readings: [row, DemoFixture.readings[6]], at: now, interval: 300, receivedAt: now)
        let widget = WidgetPresentation(snapshot: input, family: .systemLarge, original: input)
        #expect(widget.groups[0].rows.first?.historical == true)
        #expect(widget.groups[1].average != nil)
        #expect(!widget.historical && widget.reference == "09:30")
    }
}

@Test func frozenRankingAndSpeechUseOriginalSummary() throws {
    let now = DemoFixture.reference
    let readings = (0..<10).map { index in
        QuotaReading(accountID: String(index), alias: "Alias", group: .codexWeekly, token: "local-\(index)",
                     quota: Quota(remaining: Double(9 - index) / 10, resetsAt: now.addingTimeInterval(1_800),
                                  duration: 3_600, checkedAt: now))
    }
    let original = QuotaSnapshot(readings: readings, at: now, interval: 300)
    let current = QuotaSnapshot(readings: readings, at: now.addingTimeInterval(700), interval: 300)
    let widget = WidgetPresentation(snapshot: current, family: .systemLarge, original: original)
    let group = try #require(widget.groups.first)
    #expect(widget.historical && widget.reference == "Resumen de las 09:30")
    #expect(group.rows.map(\.id) == [10, 9, 8, 7, 6, 5, 4])
    #expect(!group.exhausted && group.more == "+3 más")
    for row in group.rows {
        #expect(row.spoken.contains(widget.reference) && row.spoken.contains(row.percentage))
        #expect(!row.spoken.contains("Alias") && !row.spoken.contains("Agotada") && !row.spoken.contains("renueva"))
    }
}

@Test func widgetFreezesOnlyMatchingWeightsAndKeepsPlansOutOfPrivateSpeech() throws {
    let now = DemoFixture.reference
    func snapshot(_ weight: Double, age: Double) -> QuotaSnapshot {
        let rows = [1.0, weight].enumerated().map { index, factor in
            QuotaReading(accountID: String(index), alias: "Alias", group: .codexWeekly, token: "",
                         quota: Quota(remaining: index == 0 ? 1 : 0.1, resetsAt: now.addingTimeInterval(1800),
                                      duration: 3600, checkedAt: now), plan: "Pro Lite", weight: factor)
        }
        return QuotaSnapshot(readings: rows, at: now.addingTimeInterval(age), interval: 300)
    }
    let live = snapshot(5, age: 0)
    #expect(live.groups[0].rows[1].planLabel == "Pro Lite · Peso 5×")
    let widget = WidgetPresentation(snapshot: snapshot(5, age: 700), family: .systemLarge, original: live)
    #expect(widget.groups[0].average?.percentage == "25%")
    #expect(widget.groups[0].rows.allSatisfy { !$0.spoken.contains("Pro Lite") })
    let changed = WidgetPresentation(snapshot: snapshot(1, age: 700), family: .systemLarge, original: live)
    #expect(changed.groups[0].average == nil)
}
