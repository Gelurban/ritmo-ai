import Foundation
import QuotaCore
import Testing

private struct Fixture: Decodable {
    let now: Date
    let intervalSeconds: Double
    let groups: [Group]

    struct Group: Decodable {
        let name: String
        let now: Date?
        let intervalSeconds: Double?
        let mean, ideal: Double?
        let pace, display: String?
        let partial: Bool?
        let rows: [Row]
    }

    struct Row: Decodable {
        let id: String?
        let count: Int?
        let left, ideal, age, weight: Double?
        let reset: Date?
        let status: ReadingStatus?
        let state: String
        let prediction, display, idealLabel, delta: String?
        let precise: Bool?
    }
}

@Test func sharedPaceFixture() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let fixture = try decoder.decode(Fixture.self, from: Data(contentsOf: root.appending(path: "Fixtures/pace-parity.json")))
    var demo: [QuotaReading] = []
    for group in fixture.groups {
        let now = group.now ?? fixture.now
        let kind = QuotaGroup.allCases.first { String(describing: $0) == group.name }
        let rows = group.rows.flatMap { Array(repeating: $0, count: $0.count ?? 1) }
        let readings = rows.enumerated().map { index, row in
            let reset = row.reset ?? row.ideal.map { now.addingTimeInterval($0 * 6048) }
            let quota = row.left.flatMap {
                Quota(remaining: $0 / 100, resetsAt: reset, duration: 604800,
                      checkedAt: now.addingTimeInterval(-(row.age ?? 0)))
            }
            return QuotaReading(accountID: row.id ?? String(index), alias: "A", group: kind ?? .codexWeekly,
                                token: "", quota: quota, status: row.status ?? .ok, weight: row.weight)
        }
        if kind != nil { demo += readings }
        let snapshot = QuotaSnapshot(readings: readings, at: now, interval: group.intervalSeconds ?? fixture.intervalSeconds)
        let result = try #require(snapshot.groups.first)
        #expect(result.rows.count == rows.count)
        for (row, expected) in zip(result.rows, rows) {
            #expect((row.summary?.pace?.label ?? row.availability.label) == expected.state)
            if let display = expected.display { #expect(row.summary?.percentage == display) }
            if let label = expected.idealLabel { #expect(row.summary?.idealLabel == label) }
            if let delta = expected.delta { #expect(PaceSummary.delta(row.summary?.points) == delta) }
            if let precise = expected.precise { #expect(row.summary?.roundedMarginHidesPace == precise) }
            if let summary = row.summary {
                if let ideal = expected.ideal {
                    #expect(abs((summary.ideal ?? -1) * 100 - ideal) < 1e-10)
                } else { #expect(summary.ideal == nil) }
            } else {
                #expect(row.forecast == nil && row.secondsLeft == nil)
            }
            if let prediction = expected.prediction {
                switch row.forecast {
                case .remainingAtReset(let fraction): #expect(PaceSummary.percent(fraction) == prediction)
                case .runsOut(let seconds):
                    #expect((seconds <= 0 ? "Podría agotarse pronto" : PaceSummary.duration(seconds)) == prediction)
                case nil: #expect(prediction == "Inicio de ciclo")
                }
            }
        }
        if group.partial == true { #expect(result.average == nil) }
        if let mean = group.mean {
            let average = try #require(result.average)
            #expect(abs(average.remaining * 100 - mean) < 1e-10)
            if let ideal = group.ideal {
                #expect(abs((average.ideal ?? -1) * 100 - ideal) < 1e-10)
            } else { #expect(average.ideal == nil) }
            if let pace = group.pace { #expect(average.pace?.label == pace) }
            if let display = group.display { #expect(average.percentage == display) }
        }
    }
    let snapshot = QuotaSnapshot(readings: demo, at: fixture.now, interval: fixture.intervalSeconds)
    #expect(Set(demo.map(\.accountID)).count == 5 && demo.count == 7)
    #expect(snapshot.providers.map(\.alert) == [.exhausted, .highSpend, nil])
    #expect(snapshot.groups.flatMap(\.rows).map(\.id) == DemoFixture.snapshot.groups.flatMap(\.rows).map(\.id))
}
