import AppKit
import QuotaCore
import RitmoUI
import SwiftUI
import Testing
import WidgetKit
@testable import RitmoMac

@MainActor
struct RenderSnapshotsTests {
    private nonisolated static let output = ProcessInfo.processInfo.environment["RITMO_RENDER_SNAPSHOTS_DIR"] ?? ""

    @Test(.enabled(if: !output.isEmpty))
    func renderDemo() throws {
        let directory = URL(filePath: Self.output, directoryHint: .isDirectory).resolvingSymlinksInPath()
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().resolvingSymlinksInPath()
        try #require(Self.output.hasPrefix("/") && !directory.pathComponents.starts(with: root.pathComponents))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let demo = DemoFixture.snapshot

        func save(_ bitmap: NSBitmapImageRep, _ name: String) throws {
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appending(path: name + ".png"), options: .atomic)
        }

        for (name, compact, badge, dark) in [
            ("normal-dark", false, false, true), ("normal-light", false, false, false),
            ("compact-dark", true, false, true), ("demo-dark", false, true, true)
        ] {
            let item = StatusImage(providers: demo.providers, compact: compact, demo: badge)
            let appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(item.width) * 2,
                pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = NSSize(width: item.width, height: 24)
            let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
            appearance.performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = context
                NSColor(white: dark ? 0.16 : 0.93, alpha: 1).setFill()
                NSRect(origin: .zero, size: bitmap.size).fill()
                item.image(selected: false).draw(at: NSPoint(x: 3, y: 3), from: .zero,
                                                operation: .sourceOver, fraction: 1)
            }
            try save(bitmap, "menubar-" + name)
        }

        // Host AppKit controls and scroll views in an offscreen window. No desktop capture.
        func render(_ view: some View, _ name: String) throws {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try save(bitmap, name)
        }

        for expanded in [false, true] {
            let state = PanelState()
            if expanded { state.show(row: demo.groups[0].rows[0].id) }
            try render(RitmoPanelView(snapshot: demo, state: state, refresh: {}, quit: {}),
                       expanded ? "panel-expanded-detail" : "panel-summary")
        }
        let sizes: [(WidgetFamily, String, CGFloat, CGFloat)] = [
            (.systemMedium, "medium", 344, 164), (.systemLarge, "large", 344, 360),
            (.systemExtraLarge, "extralarge", 720, 360)
        ]
        for (family, name, width, height) in sizes {
            try render(RitmoWidgetView(snapshot: demo, family: family, useIndices: false)
                .padding(16).frame(width: width, height: height).background(Color.black), "widget-" + name)
        }
    }
}
