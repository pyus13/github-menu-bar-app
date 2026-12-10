import Cocoa
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    var statusItem: NSStatusItem?
    var popover: NSPopover?
    var setupWindow: NSWindow?
    var settingsWindow: NSWindow?
    private var unreadDotView: NSView?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationManager.shared.configure()

        // Optional headless screenshot capture mode for design verification
        if let dirIndex = CommandLine.arguments.firstIndex(of: "--capture-screenshots"),
           dirIndex + 1 < CommandLine.arguments.count {
            let outputDir = CommandLine.arguments[dirIndex + 1]
            Task { @MainActor in
                await ScreenshotRenderer.renderAll(to: outputDir)
                NSApplication.shared.terminate(nil)
            }
            return
        }

        // Observe global app notifications
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(closePopover),
            name: NSNotification.Name("ClosePopover"),
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenSettings(_:)),
            name: NSNotification.Name("OpenSettingsWindow"),
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenSetup),
            name: NSNotification.Name("OpenSetupWindow"),
            object: nil
        )

        if !TokenManager.shared.hasToken() {
            showSetupWindow()
        } else {
            setupMenuBar()
            Task {
                await PRDataStore.shared.refresh(manual: true)
            }
            PRDataStore.shared.startAutoRefresh()
        }
    }

    // MARK: - Menu Bar & Popover

    func setupMenuBar() {
        guard statusItem == nil else {
            updateMenuBarAppearance()
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        if let button = item.button {
            let symbol = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "GitHub Pull Requests")
            symbol?.isTemplate = true
            button.image = symbol
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover)
            button.target = self

            // Small accent dot subview for unread human activity (keeps base icon strictly template)
            let dot = NSView(frame: NSRect(x: 15, y: 12, width: 6, height: 6))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            dot.isHidden = true
            button.addSubview(dot)
            unreadDotView = dot
        }

        // Native NSPopover — 400 pt wide, dynamically sized to content up to 560 pt max
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        let hostingController = NSHostingController(rootView: MenuBarView())
        hostingController.sizingOptions = [.preferredContentSize]
        pop.contentViewController = hostingController
        popover = pop

        // Reactively update menu bar dot & optional count
        Publishers.CombineLatest(
            PRDataStore.shared.$unreadInboxCount,
            AppSettings.shared.$showMenuBarCount
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            self?.updateMenuBarAppearance()
        }
        .store(in: &cancellables)

        updateMenuBarAppearance()
    }

    private func updateMenuBarAppearance() {
        guard let button = statusItem?.button else { return }

        let unread = PRDataStore.shared.unreadInboxCount
        let showCount = AppSettings.shared.showMenuBarCount

        // Keep icon strictly template so macOS tints it accurately in Light & Dark mode
        let symbol = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "GitHub Pull Requests")
        symbol?.isTemplate = true
        button.image = symbol

        if showCount && unread > 0 {
            button.title = " \(unread)"
        } else {
            button.title = ""
        }

        unreadDotView?.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        unreadDotView?.isHidden = (unread == 0)
    }

    @objc func togglePopover() {
        guard let popover, let button = statusItem?.button else { return }

        if popover.isShown {
            closePopover()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()

            // Refresh in background if last update is older than 30 seconds
            if let last = PRDataStore.shared.lastRefreshTime, Date().timeIntervalSince(last) < 30 {
                return
            }
            Task {
                await PRDataStore.shared.refresh(manual: false)
            }
        }
    }

    @objc func closePopover() {
        popover?.performClose(nil)
    }

    // MARK: - Dedicated Windows (Setup & Settings)

    @objc private func handleOpenSetup() {
        settingsWindow?.close()
        showSetupWindow()
    }

    func showSetupWindow() {
        if let existing = setupWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let setupView = SetupView { [weak self] in
            guard let self else { return }
            self.setupWindow?.close()
            self.setupWindow = nil
            self.setupMenuBar()
            Task {
                await PRDataStore.shared.refresh(manual: true)
            }
            PRDataStore.shared.startAutoRefresh()
        }

        let hostingView = NSHostingView(rootView: setupView)
        let naturalSize = hostingView.fittingSize
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: max(naturalSize.height, 340)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "GitHub PR Menu Bar Setup"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = hostingView
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        setupWindow = window
    }

    @objc private func handleOpenSettings(_ notification: Notification) {
        let tab = (notification.object as? SettingsTab) ?? .general
        showSettingsWindow(tab: tab)
    }

    func showSettingsWindow(tab: SettingsTab = .general) {
        if let existing = settingsWindow {
            existing.contentView = NSHostingView(rootView: SettingsView(initialTab: tab))
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(initialTab: tab))
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing == setupWindow {
            setupWindow = nil
            // If user closed Setup without signing in and no menu bar item exists, quit cleanly
            if !TokenManager.shared.hasToken() && statusItem == nil {
                NSApplication.shared.terminate(nil)
            }
        } else if closing == settingsWindow {
            settingsWindow = nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        PRDataStore.shared.stopAutoRefresh()
    }
}
