import os
import Foundation
import QuotaCore
import Testing
@testable import RitmoClient

let stamp = "2027-01-11T09:30:00Z"
let now = Date(timeIntervalSince1970: 1799659800)
let origin = try! ServerOrigin("https://one.invalid")
let candidate = try! ServerOrigin("https://two.invalid:8443")
let weekly = #"{"key":"weekly","durationMinutes":10080,"usedPercent":54,"remainingPercent":46,"resetsAt":"2027-01-11T09:35:00.000Z"}"#
let fable = weekly.replacingOccurrences(of: "weekly", with: "fable")

func account(_ id: String = "a", provider: String = "claude", alias: String = "A",
             checked: String? = stamp, status: String = "ok", windows: [String] = [weekly]) -> String {
    let date = checked.map { "\"\($0)\"" } ?? "null"
    return """
    {"id":"\(id)","provider":"\(provider)","alias":"\(alias)","checkedAt":\(date),
    "status":"\(status)","windows":[\(windows.joined(separator: ","))]}
    """
}

func data(_ accounts: [String] = [account()], interval: Int = 300, generated: String = stamp) -> Data {
    Data("""
    {"version":1,"generatedAt":"\(generated)","intervalSeconds":\(interval),"extra":true,
    "accounts":[\(accounts.joined(separator: ","))]}
    """.utf8)
}

@Test func originValidation() throws {
    #expect(try ServerOrigin("HTTPS://ONE.invalid:443/") == origin)
    #expect(try ServerOrigin("https://two.invalid:8443/") == candidate)
    #expect(try ServerOrigin("https://two.invalid:08443/") == candidate)
    #expect(try ServerOrigin("https://[::1]:9443").url.port == 9443)
    #expect(try ServerOrigin("https://192.0.2.1").url.host == "192.0.2.1")
    for value in ["http://one.invalid", "https://", "https:///path", "https://x@one.invalid",
                  "https://x:y@one.invalid", "https://one.invalid/path", "https://one.invalid//",
                  "https://one.invalid?", "https://one.invalid/#", "https://one.invalid:0",
                  "https://one.invalid:65536", "https://one.invalid:", "https://-a.invalid",
                  "https://a..invalid", "https://one.invalid:9999999999999999999999999", "https://%61.invalid", "https://999.1.1.1", "https://a b"] {
        #expect(throws: RitmoClientError.invalidOrigin) { try ServerOrigin(value) }
    }
}

@Test func ephemeralTransportAndBlockedRedirect() throws {
    let configuration = URLSessionRitmoTransport.configuration()
    #expect(configuration.httpShouldSetCookies == false)
    #expect(configuration.httpCookieAcceptPolicy == .never)
    #expect(configuration.httpCookieStorage == nil && configuration.urlCache == nil)
    #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    #expect(configuration.timeoutIntervalForResource == 10 && configuration.timeoutIntervalForRequest == 10)
    let widget = URLSessionRitmoTransport.configuration(timeout: 7)
    #expect(widget.timeoutIntervalForResource == 7 && widget.timeoutIntervalForRequest == 7)
    #expect(widget.urlCredentialStorage == nil && widget.urlCache == nil && widget.httpCookieStorage == nil)
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let response = try #require(HTTPURLResponse(url: origin.url, statusCode: 302, httpVersion: nil, headerFields: nil))
    let called = OSAllocatedUnfairLock(initialState: false)
    RedirectBlocker().urlSession(session, task: session.dataTask(with: origin.url),
        willPerformHTTPRedirection: response, newRequest: URLRequest(url: candidate.url)) { request in
        #expect(request == nil)
        called.withLock { $0 = true }
    }
    #expect(called.withLock { $0 })
    try URLSessionRitmoTransport.validate(status: 200)
    for (code, failure) in [(301, RitmoClientError.redirectBlocked), (307, .redirectBlocked),
                            (403, .accessDenied), (404, .clientError(404)), (503, .serverError(503)),
                            (204, .unexpectedResponse)] {
        #expect(throws: failure) { try URLSessionRitmoTransport.validate(status: code) }
    }
}

@Test func strictEnvelopeAndIdentities() throws {
    #expect(throws: RitmoClientError.incompatibleVersion(2)) {
        try SnapshotParser.parse(Data(#"{"version":2}"#.utf8))
    }
    for input in [data(interval: 299), data(interval: 86401), data([account(), account()]),
                  data([account(windows: [weekly, weekly])]), data([account(windows: ["{}"])]),
                  data(generated: "bad"), Data()] {
        #expect(throws: RitmoClientError.invalidPayload) { try SnapshotParser.parse(input) }
    }
    let payload = try SnapshotParser.parse(data(interval: 86400, generated: "2027-01-11T09:30:00.125Z"))
    #expect(payload.generatedAt == now.addingTimeInterval(0.125))
    #expect(payload.accounts.first?.checkedAt == now)
    #expect(payload.accounts.first?.windows.first?.resetsAt == now.addingTimeInterval(300))
}

@Test func isolatesWindowsAndIgnoresExtensions() throws {
    for invalid in [("10080","0"), ("10080","-10"), ("10080","1e308"), ("54","101"),
                    ("46","-1"), ("46","null"), ("46","false"), ("2027-01-11","bad")] {
        let damaged = weekly.replacingOccurrences(of: invalid.0, with: invalid.1)
        let payload = try SnapshotParser.parse(data([account(windows: [damaged, fable]), account("b")]))
        #expect(payload.accounts[0].invalidKeys == ["weekly"])
        #expect(payload.accounts[0].windows.map(\.key) == ["fable"])
        #expect(payload.accounts[1].windows.count == 1)
    }
    let windows = ["3p-weekly", "gemini-5h", "gemini-weekly", "weekly", "fable"].map {
        weekly.replacingOccurrences(of: "weekly", with: $0)
    }
    let payload = try SnapshotParser.parse(data([
        account(provider: "antigravity", windows: windows), account("b", provider: "codex", windows: windows),
        #"{"id":"c","provider":"other"}"#, account("d", checked: nil), account("e", status: "new")
    ]))
    #expect(payload.accounts.map(\.id) == ["a","b","d","e"])
    #expect(payload.accounts[0].windows.map(\.key) == ["gemini-weekly"])
    #expect(payload.accounts[1].windows.map(\.key) == ["weekly"])
    let cache = QuotaCache(origin: origin, generation: 1, receivedAt: now, snapshot: payload, previous: nil)
    let group = cache.evaluate(at: now).groups[0]
    #expect(group.rows.map(\.availability) == [.noReading, .unavailable])
    #expect(group.average == nil)
}

@Test func resetCreditsAreOptionalAndIsolatedFromQuotaValidation() throws {
    func window(_ credits: String?) -> String {
        guard let credits else { return weekly }
        return weekly.dropLast() + ",\"resetCredits\":" + credits + "}"
    }
    let valid = #"{"availableCount":3,"expirations":["2027-01-11T09:32:00Z","2027-01-11T09:31:00.000Z"]}"#
    let inputs: [String?] = [
        nil, "null", "false", #"{"availableCount":1,"expirations":["bad"]}"#,
        #"{"availableCount":0,"expirations":["2027-01-11T09:32:00Z"]}"#,
        #"{"availableCount":-1,"expirations":[]}"#, #"{"availableCount":"2","expirations":[]}"#
    ]
    for input in inputs {
        let payload = try SnapshotParser.parse(data([
            account(provider: "codex", windows: [window(input)]),
            account("b", provider: "codex", windows: [window(valid)])
        ]))
        #expect(payload.accounts.allSatisfy { $0.invalidKeys.isEmpty && $0.windows.count == 1 })
        let first = try #require(payload.accounts[0].windows.first)
        #expect(first.resetCredits == nil && first.remainingPercent == 46)
        #expect(first.resetsAt == now.addingTimeInterval(300))
        let expected = BankedResets(availableCount: 3, expirations: [now.addingTimeInterval(60), now.addingTimeInterval(120)])
        #expect(payload.accounts[1].windows.first?.resetCredits == expected)
    }
    let box = try Sandbox()
    defer { try? box.clean() }
    try box.activate(data([account(provider: "codex", windows: [window(valid)])]))
    let cache = try box.cache()
    let midway = cache.evaluate(at: now.addingTimeInterval(60)).groups[0].rows[0]
    #expect(midway.bankedResets == BankedResets(availableCount: 2, expirations: [now.addingTimeInterval(120)]))
    #expect(cache.evaluate(at: now.addingTimeInterval(120)).groups[0].rows[0].bankedResets == BankedResets(availableCount: 1))
}

@Test func badSampleDateAndRepeatedUnknownWindowsAreLocal() throws {
    let extra = #"{"key":"future-window"}"#
    let payload = try SnapshotParser.parse(data([
        account(checked: "not-a-date"), account("b", windows: [extra, weekly, extra])
    ]))
    #expect(payload.accounts[0].checkedAt == nil)
    #expect(payload.accounts[1].windows.map(\.key) == ["weekly"])
    let cache = QuotaCache(origin: origin, generation: 1, receivedAt: now, snapshot: payload, previous: nil)
    #expect(cache.evaluate(at: now).groups[0].rows.map(\.availability) == [.noReading, .available])
}

@Test func planAndWeightSurviveCacheRoundTripAcrossClaudeLimits() throws {
    func sample(_ id: String, _ details: String, _ amount: Int) -> String {
        let w = weekly.replacingOccurrences(of: "46", with: String(amount))
            .replacingOccurrences(of: "54", with: String(100 - amount))
        let f = fable.replacingOccurrences(of: "46", with: String(100 - amount))
            .replacingOccurrences(of: "54", with: String(amount))
        return account(id, windows: [w, f]).dropLast() + "," + details + "}"
    }
    let box = try Sandbox()
    defer { try? box.clean() }
    let a = sample("a", #""plan":"Pro","weight":1"#, 100)
    try box.activate(data([a, sample("b", #""plan":"Max","weight":5"#, 10)]))
    let groups = try box.cache().evaluate(at: now).groups
    #expect(groups.map(\.weighted) == [true, true])
    #expect(groups.map { $0.average?.percentage } == ["25%", "75%"])
    #expect(groups[1].rows.map { $0.reading.plan } == ["Pro", "Max"])
    for value in ["null", "0", "-1", "false", "1e300", #""5""#] {
        let payload = try SnapshotParser.parse(data([a, sample("b", #""plan":{},"weight":"# + value, 10)]))
        let cache = QuotaCache(origin: origin, generation: 1, receivedAt: now, snapshot: payload, previous: nil)
        let group = cache.evaluate(at: now).groups[0]
        #expect(!group.weighted && group.average?.percentage == "55%")
        #expect(group.rows[1].reading.plan == nil && group.rows[1].reading.weight == nil)
    }
}
