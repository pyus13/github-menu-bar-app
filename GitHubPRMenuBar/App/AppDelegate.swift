import Cocoa
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    var statusItem: NSStatusItem?
    var popover: NSPopover?
    var setupWindow: NSWindow?
    var settingsWindow: NSWindow?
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

        UpdateManager.shared.isPopoverOpenProvider = { [weak self] in
            self?.popover?.isShown == true
        }
        UpdateManager.shared.startScheduledChecks()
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
            button.image = MenuBarIcon.image(unread: false)
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover)
            button.target = self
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

        // One template image per state: macOS tints it for light, dark, and highlighted menu bars,
        // and the unread badge is cut into the glyph instead of floating over it.
        button.image = MenuBarIcon.image(unread: unread > 0)
        button.title = (showCount && unread > 0) ? "\(unread)" : ""
        button.setAccessibilityLabel(unread > 0 ? "Pull requests, \(unread) unread" : "Pull requests")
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
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 600),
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
        UpdateManager.shared.stopScheduledChecks()
    }
}

// MARK: - Menu bar icon

/// The menu bar glyph: the same pull-request mark as the app icon, drawn as an 18 pt template
/// image so it reads as a native menu bar extra. The unread state adds a badge knocked out of
/// the glyph (like Mail and Messages) rather than a coloured dot laid over it.
enum MenuBarIcon {
    private static var cache: [Bool: NSImage] = [:]

    static func image(unread: Bool) -> NSImage {
        if let cached = cache[unread] { return cached }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            draw(unread: unread)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = unread ? "Pull requests, unread activity" : "Pull requests"
        cache[unread] = image
        return image
    }

    private static func draw(unread: Bool) {
        let stroke: CGFloat = 1.5
        let ring: CGFloat = 1.85
        let left: CGFloat = 4.5, right: CGFloat = 12.5
        let top: CGFloat = 4.5, bottom: CGFloat = 13.5
        let bend: CGFloat = 2.5
        let tip: CGFloat = 8.7, arm: CGFloat = 1.7
        let badgeCenter = NSPoint(x: 15.4, y: 2.6)
        let badgeRadius: CGFloat = 2.3, badgeGap: CGFloat = 1.1

        NSGraphicsContext.saveGraphicsState()
        if unread {
            // Clip away a ring around the badge so the glyph never touches it.
            let clip = NSBezierPath(rect: NSRect(x: 0, y: 0, width: 18, height: 18))
            let r = badgeRadius + badgeGap
            clip.appendOval(in: NSRect(x: badgeCenter.x - r, y: badgeCenter.y - r, width: r * 2, height: r * 2))
            clip.windingRule = .evenOdd
            clip.addClip()
        }

        NSColor.black.setStroke()
        func node(_ x: CGFloat, _ y: CGFloat) {
            let path = NSBezierPath(ovalIn: NSRect(x: x - ring, y: y - ring, width: ring * 2, height: ring * 2))
            path.lineWidth = stroke
            path.stroke()
        }
        node(left, top); node(left, bottom); node(right, bottom)

        let path = NSBezierPath()
        path.lineWidth = stroke
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        // Left branch.
        path.move(to: NSPoint(x: left, y: top + ring + stroke / 2))
        path.line(to: NSPoint(x: left, y: bottom - ring - stroke / 2))
        // Right branch rising and bending into the arrow.
        path.move(to: NSPoint(x: right, y: bottom - ring - stroke / 2))
        path.line(to: NSPoint(x: right, y: top + bend))
        path.appendArc(from: NSPoint(x: right, y: top), to: NSPoint(x: right - bend, y: top), radius: bend)
        path.line(to: NSPoint(x: tip, y: top))
        // Arrow head.
        path.move(to: NSPoint(x: tip + arm, y: top - arm))
        path.line(to: NSPoint(x: tip, y: top))
        path.line(to: NSPoint(x: tip + arm, y: top + arm))
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()

        if unread {
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius,
                                        width: badgeRadius * 2, height: badgeRadius * 2)).fill()
        }
    }
}
