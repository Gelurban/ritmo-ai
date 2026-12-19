import SwiftUI
import AppKit
import Testing
import QuotaCore
import RitmoUI
import Foundation
@testable import RitmoMac

@Test func widgetAndHostUseMatchingBuildIdentities() throws {
    let app = Bundle.main
    let plugins = try #require(app.builtInPlugInsURL)
    let widget = try #require(Bundle(url: plugins.appending(path: "RitmoWidgets.appex")))
    let appID = try #require(app.bundleIdentifier)
    #expect(widget.bundleIdentifier == appID + ".widgets")
    #if DEBUG
    #expect(appID.hasSuffix(".debug.mac"))
    let scheme = "ritmo-debug"
    #else
    #expect(!appID.hasSuffix(".debug.mac"))
    let scheme = "ritmo"
    #endif
    let types = try #require(app.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]])
    #expect(types.first?["CFBundleURLSchemes"] as? [String] == [scheme])
    #expect(widget.infoDictionary?["RitmoURLScheme"] as? String == scheme)
    #expect(QuotaSnapshot.summaryURL.scheme == scheme)
    #expect(Provider.codex.groupURL.scheme == scheme)
}

@Test func statusItemWidthsAndWarnings() {
    let providers = DemoFixture.snapshot.providers
    let normal = StatusImage(providers: providers, compact: false)
    let compact = StatusImage(providers: providers, compact: true)
    #expect((210...240).contains(normal.width))
    #expect((115...135).contains(compact.width))
    #expect(normal.image(selected: false).size.width <= normal.width)
    #expect(compact.image(selected: true).size.width <= compact.width)
    #expect(providers[0].help.contains("Claude semanal con margen. Fable A agotada"))
    #expect(providers[1].help.contains("Codex B con gasto alto"))
}

@Test @MainActor func deepLinksAndEscape() throws {
    let snapshot = DemoFixture.snapshot
    let state = PanelState()
    for row in snapshot.groups.flatMap(\.rows) {
        state.show(row: snapshot.rowID(for: row.url))
        #expect(state.expanded == row.id)
        #expect(state.goBack())
        #expect(state.expanded == nil)
        #expect(!state.goBack())
    }
    let scheme = try #require(QuotaSnapshot.summaryURL.scheme)
    for value in ["\(scheme)://summary", "\(scheme)://row/unknown", "\(scheme)://row/d02?x", "\(scheme)://row/d02/extra",
                  "\(scheme)://row/d02#test", "\(scheme)://row", "other://row/d02"] {
        let url = try #require(URL(string: value))
        #expect(snapshot.rowID(for: url) == nil)
    }
}

@Test func appVerifiesProbeAndDetectsMissingAccess() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = SharedContainer(directory: directory)
    let reader = SharedContainer(directory: directory)
    for date in [DemoFixture.reference, Date.now] {
        let expected = SharedContainer.Status.available(.init(origin: .ritmoMac, timestamp: date))
        #expect(app.writeAndVerify(at: date) == expected)
        #expect(reader.read() == expected)
    }
    for container in [SharedContainer(directory: nil), SharedContainer(directory: directory.appendingPathComponent("missing"))] {
        guard case .unavailable = container.writeAndVerify() else {
            Issue.record("La escritura debería fallar sin contenedor")
            continue
        }
    }
}

@Test func notchAndScreenGeometry() {
    let screen = CGRect(x: -1600, y: 100, width: 1600, height: 900)
    let left = CGRect(x: -1600, y: 970, width: 700, height: 30)
    let right = CGRect(x: -700, y: 970, width: 700, height: 30)
    func visible(_ x: CGFloat, _ y: CGFloat = 975) -> Bool {
        visibleAnchor(CGRect(x: x, y: y, width: 100, height: 20), screen: screen, left: left, right: right)
    }
    #expect(visible(-1000))
    #expect(visible(-700))
    #expect(!visible(-999))
    #expect(!visible(-701))
    #expect(!visible(-850))
    #expect(visible(-850, 950))
    #expect(!visible(20))
    #expect(!visibleAnchor(CGRect(x: -850, y: 975, width: 100, height: 20),
                           screen: screen, left: left, right: nil))
    #expect(visibleAnchor(CGRect(x: -850, y: 975, width: 100, height: 20),
                          screen: screen, left: nil, right: nil))
}

@Test func coldWidgetLinkWaitsForStatusItem() {
    let snapshot = DemoFixture.snapshot
    let row = snapshot.groups[1].rows[0]
    for visible in [true, false] {
        var coordinator = PresentationCoordinator(snapshot: snapshot)
        #expect(coordinator.open(row.url, hasAnchor: false) == nil)
        #expect(coordinator.reopen(hasAnchor: false) == nil)
        let request = coordinator.statusItemReady(hasAnchor: visible)
        #expect(request == .init(surface: visible ? .popover : .window, row: row.id, fromWidget: true))
        #expect(coordinator.statusItemReady(hasAnchor: visible) == nil)
    }
}

@Test func silentLaunchAndFinderReopen() {
    for visible in [true, false] {
        var coordinator = PresentationCoordinator(snapshot: DemoFixture.snapshot)
        #expect(coordinator.statusItemReady(hasAnchor: visible) == nil)
        #expect(coordinator.reopen(hasAnchor: true) == .init(surface: .popover, row: nil))
        #expect(coordinator.reopen(hasAnchor: false) == .init(surface: .window, row: nil))
    }
}

@Test func statusSlotsFitAndStayFixed() {
    func providers(_ fraction: Double) -> [ProviderSummary] {
        let rows = Provider.allCases.map { provider in
            QuotaReading(accountID: provider.rawValue, alias: "A", group: provider.weekly, token: provider.rawValue,
                         quota: Quota(remaining: fraction, resetsAt: nil, duration: 100, checkedAt: DemoFixture.reference))
        }
        return QuotaSnapshot(readings: rows, at: DemoFixture.reference, interval: 300).providers
    }
    for compact in [true, false] {
        let small = StatusImage(providers: providers(0.09), compact: compact)
        let full = StatusImage(providers: providers(1), compact: compact)
        #expect(small.width == full.width)
        #expect(small.width == (compact ? 135 : 240))
        let canvas = small.image(selected: false).size
        for index in small.providers.indices {
            let slot = small.slot(at: index)
            #expect(slot == full.slot(at: index))
            #expect(slot.symbol.minX > CGFloat(index) * small.slotWidth)
            #expect(slot.alert.maxX < CGFloat(index + 1) * small.slotWidth)
            #expect(slot.alert.maxX < canvas.width)
            #expect(slot.alert.minX >= slot.meter.maxX + 1)
            #expect(slot.meter.minX > (slot.percentage ?? slot.symbol).maxX)
            if let box = slot.percentage {
                let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
                #expect("100%".size(withAttributes: [.font: font]).width <= box.width)
            }
        }
    }
}

@Test func statusTintContrast() throws {
    func luminance(_ color: NSColor) throws -> CGFloat {
        let rgb = try #require(color.usingColorSpace(.sRGB))
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
    for provider in Provider.allCases {
        for dark in [true, false] {
            let background = try luminance(NSColor(white: dark ? 0.25 : 0.8, alpha: 1))
            func ratio(increased: Bool) throws -> CGFloat {
                let tint = try luminance(StatusImage.tint(provider, dark: dark, increased: increased))
                return (max(background, tint) + 0.05) / (min(background, tint) + 0.05)
            }
            let normal = try ratio(increased: false)
            #expect(normal >= 3)
            #expect(try ratio(increased: true) > normal)
        }
    }
}

@Test @MainActor func panelFitsShortContentAndCapsLongContent() {
    func height(_ readings: [QuotaReading]) -> CGFloat {
        let snapshot = QuotaSnapshot(readings: readings, at: DemoFixture.reference, interval: 300)
        let view = RitmoPanelView(snapshot: snapshot, state: PanelState(), refresh: {}, quit: {})
        return NSHostingController(rootView: view).view.fittingSize.height
    }
    let short = height([DemoFixture.readings[6]])
    let demo = height(DemoFixture.readings)
    let long = height((0..<20).map {
        QuotaReading(accountID: String($0), alias: "A", group: .codexWeekly, token: String($0), quota: nil)
    })
    #expect(short > 100 && short < 560)
    #expect(demo > short && demo < 560)
    #expect(long > demo && long <= 560)
}

@Test func competingProbeWritesReadBackTheirOwnTimestamp() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    await withTaskGroup(of: Void.self) { tasks in
        for offset in 0..<8 {
            tasks.addTask {
                let timestamp = DemoFixture.reference.addingTimeInterval(Double(offset))
                let result = SharedContainer(directory: directory).writeAndVerify(at: timestamp)
                #expect(result == .available(.init(origin: .ritmoMac, timestamp: timestamp)))
            }
        }
    }
}

@Test func readyStatusItemOpensImmediatelyAndRejectsForeignSchemes() throws {
    let snapshot = DemoFixture.snapshot
    let row = snapshot.groups[0].rows[0]
    var coordinator = PresentationCoordinator(snapshot: snapshot)
    _ = coordinator.statusItemReady(hasAnchor: true)
    #expect(coordinator.open(row.url, hasAnchor: true) == .init(surface: .popover, row: row.id, fromWidget: true))
    let unrelated = try #require(URL(string: "other://row/d01"))
    #expect(coordinator.open(unrelated, hasAnchor: false) == nil)
    #expect(coordinator.reopen(hasAnchor: false) == .init(surface: .window, row: nil))
}

@Test func relativeNotchAreasOnSecondaryDisplay() {
    for origin in [CGPoint(x: -1600, y: 120), CGPoint(x: 200, y: -900), CGPoint(x: 200, y: 0)] {
        let screen = CGRect(origin: origin, size: CGSize(width: 1600, height: 900))
        for global in [true, false] {
            let left = CGRect(x: global ? screen.minX : 0, y: global ? screen.maxY - 30 : 870, width: 700, height: 30)
            let right = left.offsetBy(dx: 900, dy: 0)
            let frame = CGRect(x: screen.midX - 40, y: screen.maxY - 25, width: 80, height: 20)
            #expect(!visibleAnchor(frame, screen: screen, left: left, right: right))
            #expect(visibleAnchor(frame.offsetBy(dx: 140, dy: 0), screen: screen, left: left, right: right))
        }
    }
}

@Test func keyboardShortcutsAreSharedByBothSurfaces() {
    #expect(PanelShortcut(keyCode: 0, characters: "r", modifiers: .command) == .refresh)
    #expect(PanelShortcut(keyCode: 0, characters: ",", modifiers: .command) == .settings)
    #expect(PanelShortcut(keyCode: 0, characters: "q", modifiers: .command) == .quit)
    #expect(PanelShortcut(keyCode: 53, characters: nil, modifiers: []) == .escape)
    #expect(PanelShortcut(keyCode: 0, characters: "r", modifiers: []) == nil)
}

@Test @MainActor func appKitKeyboardEventsTraverseRowsAndRestoreFocus() throws {
    let state = PanelState(connection: .server("https://test.invalid"))
    let snapshot = DemoFixture.snapshot
    let rows = snapshot.groups.flatMap(\.rows)
    var closed = false
    var refreshed = false
    func press(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                 timestamp: 0, windowNumber: 0, context: nil,
                                                 characters: characters, charactersIgnoringModifiers: characters,
                                                 isARepeat: false, keyCode: code))
        let key = try #require(PanelShortcut(event))
        let handled = key.handle(panel: state, snapshot: snapshot, refresh: { refreshed = true },
                                 send: { _ in }, close: { closed = true }, quit: {})
        #expect(handled)
    }
    try press(48, "\t")
    try press(48, "\t")
    try press(36, "\r")
    #expect(state.expanded == rows[0].id)
    try press(48, "\t")
    try press(49, " ")
    #expect(state.expanded == rows[1].id)
    try press(48, "\t", .shift)
    try press(36, "\r")
    #expect(state.expanded == rows[0].id)
    try press(48, "\t")
    try press(53, "")
    #expect(!closed && state.expanded == nil)
    try press(49, " ")
    #expect(state.expanded == rows[0].id)
    try press(15, "r", .command)
    #expect(refreshed)
    try press(43, ",", .command)
    #expect(state.page == .settings)
    try press(53, "")
    #expect(state.page == .summary && !closed)
    try press(53, "")
    #expect(closed)
}

@Test @MainActor func demoBadgeFitsBothWidthsAndAppearances() throws {
    for compact in [true, false] {
        let item = StatusImage(providers: DemoFixture.snapshot.providers, compact: compact, demo: true)
        #expect((compact ? 115...135 : 210...240).contains(item.width))
        let badge = try #require(item.badge)
        #expect(badge.maxX < item.slot(at: 0).symbol.minX)
        #expect(item.slot(at: 2).alert.maxX < item.width - 6)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let mode = try #require(NSAppearance(named: appearance))
            for selected in [true, false] {
                for increased in [true, false] {
                    let image = item.image(selected: selected, increased: increased)
                    mode.performAsCurrentDrawingAppearance {
                        #expect(image.tiffRepresentation != nil)
                    }
                }
            }
        }
    }
}

@Test @MainActor func groupLinksOpenOnlyKnownProvidersAndPreserveSettings() throws {
    let state = PanelState()
    var coordinator = PresentationCoordinator(snapshot: DemoFixture.snapshot)
    _ = coordinator.statusItemReady(hasAnchor: true)
    for provider in Provider.allCases {
        let result = coordinator.open(provider.groupURL, hasAnchor: true)
        let request = try #require(result)
        #expect(request.provider == provider && request.row == nil && request.fromWidget)
        state.show(row: request.row, provider: request.provider)
        #expect(state.page == .summary && state.highlightedProvider == provider && state.expanded == nil)
    }
    let scheme = try #require(QuotaSnapshot.summaryURL.scheme)
    for value in ["\(scheme)://group/unknown", "\(scheme)://group/codex?extra", "\(scheme)://group/claude/a",
                  "\(scheme)://row/expired", "\(scheme)://settings"] {
        let url = try #require(URL(string: value))
        let result = coordinator.open(url, hasAnchor: false)
        let request = try #require(result)
        state.show(row: request.row, provider: request.provider)
        #expect(request.surface == .window && state.highlightedProvider == nil && state.expanded == nil)
        #expect(state.connection == .demo && !state.showAliases)
    }
}

@Test @MainActor func editMenuSupportsStandardTextShortcutsAndMonitorYieldsToTextFields() {
    let menu = RitmoMac.makeMainMenu()
    let items = menu.items.compactMap(\.submenu).flatMap(\.items)
    let byKey = Dictionary(items.map { ($0.keyEquivalent, $0.action) }, uniquingKeysWith: { first, _ in first })
    #expect(byKey["v"] == #selector(NSText.paste(_:)))
    #expect(byKey["c"] == #selector(NSText.copy(_:)))
    #expect(byKey["x"] == #selector(NSText.cut(_:)))
    #expect(byKey["a"] == #selector(NSText.selectAll(_:)))
    #expect(byKey["z"] == Selector(("undo:")))
    #expect(byKey["Z"] == Selector(("redo:")))
    #expect(!PanelShortcut.activate.allowedWhileEditingText)
    #expect(!PanelShortcut.tab(backwards: false).allowedWhileEditingText)
    #expect(PanelShortcut.escape.allowedWhileEditingText)
}
