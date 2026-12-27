import AppKit
import SwiftUI
import Observation
import CotakenCore

private final class CotakenPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct PopoverHostRoot: View {
    let store: MonitorStore
    let onOpenSettings: (SubscriptionAccount?) -> Void
    let onClose: () -> Void

    var body: some View {
        PopoverRootView(
            store: store,
            onOpenSettings: onOpenSettings,
            onClose: onClose
        )
        .environment(\.cotakenPalette, store.activePalette)
        .preferredColorScheme(store.preferredColorScheme)
    }
}

private struct SettingsHostRoot: View {
    let store: MonitorStore

    var body: some View {
        SettingsView(store: store)
            .environment(\.cotakenPalette, store.activePalette)
            .preferredColorScheme(store.preferredColorScheme)
    }
}

@MainActor
final class StatusBarController: NSObject, NSWindowDelegate {
    private let store: MonitorStore
    private let statusItem: NSStatusItem
    private let panel: CotakenPopoverPanel
    private let hostingController: NSHostingController<PopoverHostRoot>
    private var settingsWindow: NSWindow?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var statusSyncTask: Task<Void, Never>?

    init(store: MonitorStore) {
        self.store = store
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let panel = CotakenPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 620),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        self.panel = panel

        var controllerRef: StatusBarController?
        let rootView = PopoverHostRoot(
            store: store,
            onOpenSettings: { account in
                controllerRef?.openSettings(for: account)
            },
            onClose: {
                controllerRef?.closePanel()
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.view.wantsLayer = true
        hostingController.view.layer?.backgroundColor = NSColor.clear.cgColor
        hostingController.sizingOptions = [.preferredContentSize]
        self.hostingController = hostingController

        super.init()
        controllerRef = self

        panel.contentViewController = hostingController
        panel.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }

        store.onThemeChanged = { [weak self] in
            self?.syncAppearance()
        }
        store.onMenuBarChanged = { [weak self] in
            self?.updateStatusItem()
        }

        syncAppearance()
        updateStatusItem()
        startStatusSyncLoop()
    }

    private func startStatusSyncLoop() {
        statusSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(750))
                guard let self, !Task.isCancelled else { break }
                self.updateStatusItem()
            }
        }
    }

    func updateStatusItem() {
        guard let button = statusItem.button else { return }

        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        if let image = NSImage(systemSymbolName: store.menuBarSymbol, accessibilityDescription: "Cotaken")?
            .withSymbolConfiguration(config) {
            image.isTemplate = true
            button.image = image
        }

        button.toolTip = store.menuBarTooltip

        if let text = store.menuBarText {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            let attr = NSAttributedString(string: " \(text)", attributes: [.font: font])
            button.attributedTitle = attr
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }
    }

    func syncAppearance() {
        let appearance: NSAppearance?
        switch store.settings.theme {
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .light: appearance = NSAppearance(named: .aqua)
        case .system: appearance = nil
        }
        NSApp.appearance = appearance
        panel.appearance = appearance
        settingsWindow?.appearance = appearance
        panel.invalidateShadow()
    }

    @objc private func togglePanel(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu()
            return
        }
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Cotaken", action: #selector(menuOpenPopover), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Refresh All", action: #selector(menuRefreshAll), keyEquivalent: "r").target = self
        if store.settings.menuBarDisplayMode == .rotate && store.rotatableMenuBarAccounts.count > 1 {
            menu.addItem(withTitle: "Next Account", action: #selector(menuNextAccount), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Cotaken", action: #selector(menuQuit), keyEquivalent: "q").target = self

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenPopover() {
        openPanel()
    }

    @objc private func menuRefreshAll() {
        Task { await store.refreshAll(force: true) }
    }

    @objc private func menuNextAccount() {
        store.advanceMenuBarRotationManually()
    }

    @objc private func menuOpenSettings() {
        openSettings(for: store.settings.accounts.first)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    func openPanel() {
        syncAppearance()
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        let width: CGFloat = 380
        let height: CGFloat = max(240, fitting.height > 100 ? fitting.height : 620)
        panel.setContentSize(NSSize(width: width, height: height))

        if let button = statusItem.button,
           let buttonWindow = button.window {
            let buttonFrameInWindow = button.convert(button.bounds, to: nil)
            let buttonRect = buttonWindow.convertToScreen(buttonFrameInWindow)
            let screenFrame = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var originX = buttonRect.midX - width / 2
            originX = max(screenFrame.minX + 8, min(originX, screenFrame.maxX - width - 8))
            let originY = buttonRect.minY - height - 6

            panel.setFrameOrigin(NSPoint(x: round(originX), y: round(originY)))
        }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installEventMonitors()
    }

    func closePanel() {
        removeEventMonitors()
        panel.orderOut(nil)
    }

    func openSettings(for account: SubscriptionAccount?) {
        closePanel()
        if let account {
            store.selectedSettingsAccountID = account.id
        } else if store.selectedSettingsAccountID == nil {
            store.selectedSettingsAccountID = store.settings.accounts.first?.id
        }

        if let window = settingsWindow {
            syncAppearance()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsHostRoot(store: store))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Cotaken Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 780, height: 610))
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.settingsWindow = window

        syncAppearance()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Event Monitors

    private func installEventMonitors() {
        removeEventMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePanel()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape
                Task { @MainActor in
                    self?.closePanel()
                }
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel {
            closePanel()
        }
    }
}
