import Foundation
import QuotaCore
import Testing
@testable import RitmoUI

@Test func demoForecasts() {
    #expect(Format.time(DemoFixture.reference) == "09:30")
    #expect(DemoFixture.snapshot.groups.flatMap(\.rows).map(\.prediction) == [
        "≈ 28% al final", "≈ 20% al final", "! Agotada", "≈ 92% al final",
        "Duraría ≈ 1d 7h", "Duraría ≈ 2d 1h", "≈ 22% al final"
    ])
}

@Test func smallFractionsAndRounding() {
    #expect(Format.percent(0.002) == "<1%")
    #expect(Format.percent(0) == "0%")
    #expect(Format.delta(-0.4) == "0 pt")
    #expect(Format.delta(-0.5) == "−1 pt")
    #expect(Format.delta(0) == "0 pt")
}

@Test func missingReadingsAndPrivateLabels() {
    let now = DemoFixture.reference
    let reading = QuotaReading(accountID: "a", alias: "A", group: .claudeWeekly, token: "a", quota: nil)
    let snapshot = QuotaSnapshot(readings: [reading], at: now, interval: 300)
    let group = snapshot.groups[0]
    #expect(group.missingLabel == "Sin lectura")
    #expect(snapshot.groups[1].missingLabel == "sin lectura")
    #expect(group.rows[0].spoken() == "Claude, cuenta A. Sin lectura.")
    #expect(group.rows[0].spoken(useIndices: true) == "Claude, cuenta 1. Sin lectura.")
    #expect(snapshot.providers[0].help == "Claude semanal sin ritmo. Claude A sin lectura vigente. Disponible sin dato.")
    #expect(snapshot.providers[0].help(useIndices: true).contains("Claude 1 sin lectura"))
    let demo = DemoFixture.snapshot.groups
    #expect(demo[0].rows[1].displayAlias(useIndices: true) == "2")
    #expect(demo[1].rows[1].displayAlias(useIndices: true) == "2")
    #expect(demo[1].rows[1].spoken(locale: Locale(identifier: "es")).contains("días"))
}

@Test func noEmptyPaceSentence() {
    let now = DemoFixture.reference
    let reading = QuotaReading(accountID: "a", alias: "A", group: .codexWeekly, token: "a",
                               quota: Quota(remaining: 0.5, resetsAt: nil, duration: 100, checkedAt: now))
    let row = QuotaSnapshot(readings: [reading], at: now, interval: 300).groups[0].rows[0]
    #expect(row.spoken() == "Codex, cuenta A. 50% disponible. Sin ideal. Sin fecha.")
}

@Test @MainActor func escapeFromSettingsAndGuide() {
    let state = PanelState()
    for page in [PanelState.Page.settings, .guide] {
        state.page = page
        #expect(state.goBack())
        #expect(state.page == .summary)
        #expect(!state.goBack())
    }
}

@Test func thresholdDetailRetainsPrecisionAndLabel() throws {
    let now = DemoFixture.reference
    for (left, label, delta) in [(0.447, "Gasto alto", "−5,3 pt"), (0.5501, "Con margen", "+5,01 pt")] {
        let q = Quota(remaining: left, resetsAt: now.addingTimeInterval(500), duration: 1000, checkedAt: now)
        let reading = QuotaReading(accountID: "a", alias: "A", group: .codexWeekly, token: "", quota: q)
        let summary = try #require(QuotaSnapshot(readings: [reading], at: now, interval: 300).groups.first?.average)
        #expect(summary.delta == label)
        #expect(summary.detailDelta == delta)
    }
}

@Test func halfPointDisplayAndDuration() {
    #expect(Format.delta((0.445 - 0.5) * 100) == "−6 pt")
    #expect(Format.delta((0.555 - 0.5) * 100) == "+6 pt")
    #expect(Format.percent(0.285) == "29%")
    #expect(Format.duration(31 * 3600) == "1d 7h")
    #expect(Format.duration(312 * 60) == "5h 12min")
    #expect(Format.duration(720) == "12min")
}

@Test @MainActor func onlyOneDetailAndTwoLevelsOfEscape() {
    let state = PanelState()
    let rows = DemoFixture.snapshot.groups.flatMap(\.rows)
    for row in rows {
        state.toggle(row.id)
        #expect(state.expanded == row.id)
    }
    #expect(state.goBack())
    #expect(state.expanded == nil)
    #expect(!state.goBack())
    state.toggle(rows[0].id)
    state.toggle(rows[0].id)
    #expect(state.expanded == nil)
    state.page = .connect
    #expect(state.goBack() && state.page == .summary)
}

@Test @MainActor func editedOriginCannotReuseValidation() {
    let state = PanelState(connection: .unconfigured)
    state.candidate = "https://candidate.invalid"
    state.validation = "1 cuenta"
    state.candidate += "/ruta"
    #expect(state.validation == nil)
    #expect(!state.connection.isActive)
}

@Test func bannersExposeHistoricalDateAndActions() {
    let now = DemoFixture.reference
    #expect(PanelWarning.offline.label(copy: now).contains("09:30"))
    #expect(PanelWarning.offline.retryTitle == "Reintentar")
    #expect(PanelWarning.offline.label(copy: nil).contains("Sin conexión"))
    #expect(PanelWarning.denied.retryTitle == "Probar conexión")
    #expect(!PanelWarning.denied.label(copy: now).contains("09:30"))
    for warning in [PanelWarning.invalid, .incompatible] {
        #expect(warning.label(copy: now).contains("09:30"))
        #expect(warning.retryTitle == nil)
    }
}

@Test @MainActor func tabAndShiftTabWrapAcrossHeaderRowsAndFooter() {
    let state = PanelState(connection: .server("https://test.invalid"))
    let snapshot = DemoFixture.snapshot
    let rows = snapshot.groups.flatMap(\.rows).map { PanelFocus.row($0.id) }
    let order: [PanelFocus] = [.refresh] + rows + [.web, .options]
    for backwards in [true, false] {
        let traversal = backwards ? Array(order.reversed()) : order
        var focus: PanelFocus?
        for target in traversal + traversal {
            focus = state.nextFocus(after: focus, backwards: backwards, in: snapshot)
            #expect(focus == target)
        }
    }
    state.connection = .revoked("https://test.invalid")
    state.warning = .denied
    #expect(state.nextFocus(after: .settings, backwards: false, in: snapshot) == .options)
    #expect(state.nextFocus(after: .options, backwards: false, in: snapshot) == .retry)
    state.showSettings()
    #expect(state.nextFocus(after: nil, backwards: false, in: snapshot) == nil)
}

@Test @MainActor func settingsChildrenReturnOneLevelAndKeepTheServerDraft() {
    let state = PanelState()
    state.showSettings()
    state.page = .guide
    #expect(state.goBack() && state.page == .settings)
    state.page = .connect
    state.candidate = "https://candidate.invalid"
    state.validation = "1 cuenta"
    state.page = .guide
    #expect(state.goBack() && state.page == .connect)
    #expect(state.goBack() && state.page == .settings)
    state.page = .connect
    #expect(state.candidate == "https://candidate.invalid" && state.validation == "1 cuenta")
    #expect(state.goBack() && state.page == .settings)
    #expect(state.goBack() && state.page == .summary)
    #expect(!state.goBack())
}
