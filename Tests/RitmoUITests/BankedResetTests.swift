import Foundation
import QuotaCore
import Testing
import WidgetKit
@testable import RitmoUI

private let now = DemoFixture.reference
private let spanish = Locale(identifier: "es_ES")

private func snapshot(count: Int, hours: [Double], at date: Date = now) -> QuotaSnapshot {
    let dates = hours.map { now.addingTimeInterval($0 * 3600) }
    let quota = Quota(remaining: 0.2, resetsAt: now.addingTimeInterval(100 * 3600),
                      duration: 168 * 3600, checkedAt: now)
    let reading = QuotaReading(accountID: "a", alias: "Privada", group: .codexWeekly, token: "local",
                               quota: quota, bankedResets: BankedResets(availableCount: count, expirations: dates))
    return QuotaSnapshot(readings: [reading], at: date, interval: 300, receivedAt: now)
}

@Test func panelAndSpeechShowNextExpirationAndAllLocalDates() throws {
    let row = snapshot(count: 2, hours: [54, 18.5]).groups[0].rows[0]
    let credits = try #require(row.resetPresentation)
    #expect(credits.panelLabel == "↻ +2 guardados · próximo en 18h 30min")
    #expect(credits.urgent && credits.total == "2 disponibles")
    let lines = credits.details(locale: spanish)
    #expect(lines.count == 2)
    #expect(lines[0].hasPrefix("Caduca en 18h 30min · 12") && lines[0].contains("2027") && lines[0].contains("4:00:00"))
    #expect(lines[1].hasPrefix("Caduca en 2d 6h · 13") && lines[1].contains("2027") && lines[1].contains("15:30:00"))
    #expect(row.spoken(locale: spanish).contains("2 reinicios guardados. El próximo caduca en 18 horas y 30 minutos"))
    let partial = snapshot(count: 2, hours: [18.5]).groups[0].rows[0]
    #expect(partial.resetPresentation?.details().last == "1 reinicio sin fecha de caducidad conocida")
}

@Test func resetBadgesPreserveForecastAndHandleUnknownDates() throws {
    for (hours, suffix, widget, urgent) in [
        ([54.0], " · caduca en 2d 6h", "+1 · 2d", false),
        ([48.0], " · caduca en 2d 0h", "+1 · 2d", true),
        ([0.5], " · caduca en 30min", "+1 · 30m", true),
        ([0.01], " · caduca en <1min", "+1 · <1m", true),
        ([], "", "+1", false)
    ] {
        let input = snapshot(count: 1, hours: hours)
        let row = input.groups[0].rows[0]
        let credits = try #require(row.resetPresentation)
        #expect(credits.panelLabel == "↻ +1 guardado" + suffix)
        #expect(credits.urgent == urgent && credits.total == "1 disponible")
        if hours.isEmpty {
            #expect(credits.details() == ["Sin fecha de caducidad conocida"])
            #expect(row.spoken().hasSuffix("1 reinicio guardado."))
        }
        let medium = WidgetPresentation(snapshot: input, family: .systemMedium)
        #expect(medium.groups[0].hasBankedResets && medium.groups[0].rows.isEmpty)
        for family in [WidgetFamily.systemLarge, .systemExtraLarge] {
            let item = WidgetPresentation(snapshot: input, family: family).groups[0].rows[0]
            #expect(item.bankedLabel == widget && item.bankedUrgent == urgent)
            #expect(item.detail == row.prediction)
            #expect(item.spoken.contains("1 reinicio guardado") && !item.spoken.contains("Privada"))
            #expect(item.spoken.contains("Caduca en") == !hours.isEmpty)
        }
    }
}

@Test func frozenWidgetUsesEntryTimeForCreditsButHasNoCountdown() throws {
    let original = snapshot(count: 2, hours: [1, 2])
    let live = WidgetPresentation(snapshot: original, family: .systemLarge).groups[0].rows[0]
    #expect(live.bankedLabel == "+2 · 1h")
    #expect(live.spoken.contains("El próximo caduca en 1 hora"))
    for family in [WidgetFamily.systemLarge, .systemExtraLarge] {
        for (elapsed, count) in [(601.0, 2), (3600, 1), (7200, 0)] {
            let label = count > 0 ? "+\(count)" : nil
            let current = snapshot(count: 2, hours: [1, 2], at: now.addingTimeInterval(elapsed))
            let panel = current.groups[0].rows[0].resetPresentation
            #expect(panel?.panelLabel.contains("caduca en") != true)
            #expect((panel?.details().count ?? 0) == count)
            let widget = WidgetPresentation(snapshot: current, family: family, original: original)
            let group = widget.groups[0]
            let row = group.rows[0]
            #expect(widget.historical && row.historical && row.reset == nil)
            #expect(group.hasBankedResets == (label != nil))
            #expect(row.bankedLabel == label && !row.bankedUrgent)
            #expect(row.spoken.contains("guardado") == (label != nil))
            #expect(!row.spoken.lowercased().contains("caduca en"))
            if elapsed == 3600 { #expect(row.spoken.contains("1 reinicio guardado")) }
        }
    }
}
