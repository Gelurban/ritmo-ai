import AppKit
import SwiftUI
import QuotaCore
import RitmoClient
import RitmoUI

private struct MacPanel: View {
    let model: RitmoAppModel

    var body: some View {
        RitmoPanelView(snapshot: model.snapshot, state: model.panel,
                       send: { action in Task { await model.perform(action) } },
                       refresh: { model.refresh(force: true) },
                       quit: { NSApp.terminate(nil) })
    }
}

enum PanelShortcut: Equatable {
    case escape, refresh, settings, quit, tab(backwards: Bool), activate

    init?(_ event: NSEvent) {
        self.init(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags)
    }

    @MainActor
    func handle(panel: PanelState, snapshot: QuotaSnapshot, refresh: () -> Void,
                send: (PanelAction) -> Void, close: () -> Void, quit: () -> Void) -> Bool {
        switch self {
        case .escape: if !panel.goBack() { close() }
        case .refresh: refresh()
        case .settings: panel.showSettings()
        case .quit: quit()
        case .tab(let backwards): return panel.moveFocus(backwards: backwards, in: snapshot)
        case .activate: return panel.activateFocus(in: snapshot, refresh: refresh, send: send)
        }
        return true
    }

    var allowedWhileEditingText: Bool {
        switch self {
        case .escape, .refresh, .settings, .quit: true
        case .tab, .activate: false
        }
    }

    init?(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        if keyCode == 53 { self = .escape; return }
        let keys = modifiers.intersection([.command, .control, .option, .shift])
        if keyCode == 48, keys == [] || keys == .shift {
            self = .tab(backwards: keys == .shift)
            return
        }
        if [36, 49, 76].contains(keyCode), keys.isEmpty { self = .activate; return }
        guard keys == .command else { return nil }
        switch characters {
        case "r": self = .refresh
        case ",": self = .settings
        case "q": self = .quit
        default: return nil
        }
    }
}

@main @MainActor
final class RitmoMac: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var model: RitmoAppModel!
    private var coordinator = PresentationCoordinator(snapshot: QuotaSnapshot(readings: [], at: .now, interval: 0))
    private let popover = NSPopover()
    private var status: NSStatusItem?
    private var auxiliary: NSWindow?
    private var keys: Any?

    static func main() {
        let app = NSApplication.shared
        let delegate = RitmoMac()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    static func makeMainMenu() -> NSMenu {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Ritmo")
        appMenu.addItem(withTitle: "Salir de Ritmo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        bar.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edición")
        editMenu.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Rehacer", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        bar.addItem(editItem)
        return bar
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard NSClassFromString("XCTestCase") == nil else { return }
        NSApp.mainMenu = Self.makeMainMenu()
        let container = SharedContainer()
        guard let store = try? container.quotaStore() else {
            let alert = NSAlert()
            alert.messageText = PanelWarning.storage.message
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        model = RitmoAppModel(engine: RitmoClientEngine(store: store), store: store,
                              login: LoginItem(), widgets: SystemWidgets(),
                              openURL: { NSWorkspace.shared.open($0) })
        if !container.usesGroup {
            model.panel.containerStatus = "Almacenamiento local. Para compartir datos con los widgets, firma la app con un App Group autorizado."
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status = item
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageOnly
        item.button?.imageScaling = .scaleNone
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(refreshImage),
                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        observeStatus()
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover.isShown || self.auxiliary?.isKeyWindow == true,
                  let shortcut = PanelShortcut(event), let model = self.model else { return event }
            let editingText = (event.window?.firstResponder ?? NSApp.keyWindow?.firstResponder) is NSTextView
            if editingText && !shortcut.allowedWhileEditingText { return event }
            let handled = shortcut.handle(panel: model.panel, snapshot: model.snapshot,
                                          refresh: { model.refresh(force: true) },
                                          send: { action in Task { await model.perform(action) } },
                                          close: self.closePanel, quit: { NSApp.terminate(nil) })
            return handled ? nil : event
        }
        Task {
            await model.start()
            for _ in 0..<15 {
                if hasAnchor { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            coordinator.snapshot = model.snapshot
            let pending = coordinator.statusItemReady(hasAnchor: hasAnchor)
            if let pending { present(pending) }
            else if model.panel.connection == .unconfigured { present(coordinator.reopen(hasAnchor: hasAnchor)) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model?.stop() }

    @objc private func wake() { Task { await model.wake() } }

    private func observeStatus() {
        withObservationTracking {
            coordinator.snapshot = model.snapshot
            refreshImage()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
    }

    @objc private func refreshImage() {
        guard let button = status?.button else { return }
        let providers = model.snapshot.providers
        let mode = model.panel.connection == .demo ? "Demo. " : ""
        let help = mode + (model.panel.warning?.message ?? providers.map(\.help).joined(separator: "\n"))
        button.toolTip = help.isEmpty ? "Abrir Ritmo" : help
        button.setAccessibilityLabel("Ritmo. " + help)
        button.highlight(popover.isShown)
        if providers.isEmpty {
            status?.length = NSStatusItem.squareLength
            button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "Ritmo")
                ?? NSImage(systemSymbolName: "chart.bar", accessibilityDescription: "Ritmo")
            button.alternateImage = nil
        } else {
            let image = StatusImage(providers: providers, compact: model.panel.compact, demo: model.panel.connection == .demo)
            status?.length = image.width
            let increased = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            button.image = image.image(selected: button.isHighlighted, increased: increased)
            button.alternateImage = image.image(selected: true, increased: increased)
        }
    }

    private var hasAnchor: Bool {
        guard let status, status.isVisible, let button = status.button, !button.isHiddenOrHasHiddenAncestor,
              let window = button.window, window.isVisible, window.occlusionState.contains(.visible),
              !button.visibleRect.isEmpty else { return false }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return NSScreen.screens.contains { screen in
            visibleAnchor(frame, screen: screen.frame, left: screen.auxiliaryTopLeftArea,
                          right: screen.auxiliaryTopRightArea)
        }
    }

    private func controller(on screen: NSScreen?) -> NSHostingController<some View> {
        let height = min(560, (screen?.visibleFrame.height ?? 620) - 60)
        let host = NSHostingController(rootView: MacPanel(model: model).frame(maxHeight: height))
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        return host
    }

    @objc private func toggle() {
        if popover.isShown || auxiliary?.isVisible == true {
            closePanel()
        } else {
            present(coordinator.reopen(hasAnchor: hasAnchor))
        }
    }

    private func closePanel() {
        popover.close()
        auxiliary?.close()
    }

    private func present(_ request: PresentationCoordinator.Request?) {
        guard let request else { return }
        let link = coordinator.snapshot.groups.flatMap(\.rows).first { $0.id == request.row }?.url
        if request.surface == .popover {
            auxiliary?.close()
            auxiliary = nil
        } else {
            popover.close()
        }
        Task {
            await model.openPanel(fromWidget: request.fromWidget)
            if request.fromWidget {
                let provider = request.provider.flatMap { model.snapshot.provider(for: $0.groupURL) }
                model.panel.show(row: link.flatMap(model.snapshot.rowID(for:)), provider: provider)
            }
            if request.surface == .popover, let button = status?.button {
                NSApp.activate()
                if !popover.isShown {
                    let host = controller(on: button.window?.screen)
                    popover.contentViewController = host
                    popover.contentSize = host.view.fittingSize
                    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                }
                popover.contentViewController?.view.window?.makeKey()
            } else {
                showWindow()
            }
        }
    }

    private func showWindow() {
        if auxiliary == nil {
            let window = NSWindow(contentViewController: controller(on: .main))
            window.styleMask = [.titled, .closable]
            window.title = "Ritmo"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            auxiliary = window
        }
        NSApp.activate()
        auxiliary?.makeKeyAndOrderFront(nil)
    }

    func popoverDidShow(_ notification: Notification) {
        status?.button?.highlight(true)
        Task { @MainActor in status?.button?.highlight(popover.isShown) }
    }

    func popoverDidClose(_ notification: Notification) {
        status?.button?.highlight(false)
        if auxiliary?.isVisible != true { model.closePanel() }
    }

    func windowWillClose(_ notification: Notification) {
        if !popover.isShown { model.closePanel() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        present(coordinator.reopen(hasAnchor: hasAnchor))
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        present(coordinator.open(url, hasAnchor: hasAnchor))
    }
}
