import Cocoa
import SwiftUI
import Combine

class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    var statusItem: NSStatusItem?
    var popover: NSPopover?
    var setupWindow: NSWindow?
    var cancellables = Set<AnyCancellable>()
    var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Check if token exists
        if !TokenManager.shared.hasToken() {
            showSetupWindow()
        } else {
            setupMenuBar()
            // Start initial refresh
            Task {
                await PRDataStore.shared.refresh()
            }
            // Start auto-refresh
            PRDataStore.shared.startAutoRefresh()
        }
    }

    func setupMenuBar() {
        // Create status item in menu bar
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "GitHub PRs")
            button.action = #selector(togglePopover)
            button.target = self
        }

        // Observe overdue PR status and update icon
        PRDataStore.shared.$hasOverduePRs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasOverdue in
                self?.updateMenuBarIcon(hasOverdue: hasOverdue)
            }
            .store(in: &cancellables)

        // Listen for close popover notification
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(closePopover),
            name: NSNotification.Name("ClosePopover"),
            object: nil
        )

        // Listen for window sheet attachment notifications
        // This helps properly handle modal sheets in the popover
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSheetPresentation),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )

        // Create popover with modern glassmorphism appearance
        // Following Apple's best practices for menu bar apps
        popover = NSPopover()
        popover?.contentSize = NSSize(width: 650, height: 600)
        popover?.behavior = .semitransient  // Closes when clicking in the window containing the positioning view
        popover?.animates = true
        popover?.delegate = self

        let hostingController = NSHostingController(rootView: MenuBarView())
        hostingController.view.wantsLayer = true
        hostingController.view.layer?.backgroundColor = .clear

        popover?.contentViewController = hostingController
    }

    @objc func togglePopover() {
        if let popover = popover {
            if popover.isShown {
                closePopover()
            } else {
                if let button = statusItem?.button {
                    // Refresh data when opening
                    Task {
                        await PRDataStore.shared.refresh()
                    }
                    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                }
            }
        }
    }

    @objc func closePopover() {
        popover?.performClose(nil)
    }

    @objc func handleSheetPresentation(_ notification: Notification) {
        // When a sheet becomes key (e.g., Settings sheet), ensure event monitor doesn't interfere
        guard let window = notification.object as? NSWindow else { return }

        // Check if this is a sheet attached to our popover
        if let popoverWindow = popover?.contentViewController?.view.window,
           window.sheetParent == popoverWindow || window.parent == popoverWindow {
            // A sheet is now active on our popover - event monitor will handle this automatically
            // by checking attachedSheet in startMonitoringOutsideClicks()
            print("📋 Sheet presented on popover - event monitor will allow interaction")
        }
    }

    func startMonitoringOutsideClicks() {
        // Use LOCAL monitor with window-based hit-testing
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self,
                  let popover = self.popover,
                  popover.isShown else {
                return event  // Pass through if popover not shown
            }

            // Get the popover window
            guard let popoverWindow = popover.contentViewController?.view.window else {
                return event  // If no popover window, pass through to be safe
            }

            // Get the event window - if nil, pass through to be safe
            guard let eventWindow = event.window else {
                return event  // No window info, pass through to allow interaction
            }

            // CRITICAL: Check if a sheet is attached to the popover window
            // SwiftUI .sheet() creates modal sheets that need full interaction
            if popoverWindow.attachedSheet != nil {
                // Pass through all events when a sheet is present
                return event
            }

            // Check if event window is a modal panel or sheet
            // This handles SwiftUI sheets and other modal dialogs
            if eventWindow.isSheet || eventWindow.isModalPanel {
                return event
            }

            // If click is in popover window, pass through to allow button actions
            if eventWindow == popoverWindow {
                return event
            }

            // Check if event window is a child/sheet of the popover window
            if eventWindow.parent == popoverWindow || eventWindow.sheetParent == popoverWindow {
                return event
            }

            // Check if clicking on menu bar button (to toggle)
            if let statusButton = self.statusItem?.button,
               eventWindow == statusButton.window {
                // Let the button handle it (will call togglePopover)
                return event
            }

            // Click is in a different window - close popover
            self.closePopover()
            return nil  // Consume the event
        }
    }

    func stopMonitoringOutsideClicks() {
        if let eventMonitor = eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    func updateMenuBarIcon(hasOverdue: Bool) {
        guard let button = statusItem?.button else { return }

        if hasOverdue {
            // Create icon with exclamation badge for overdue PRs
            // Use symbol configuration to set white color
            let config = NSImage.SymbolConfiguration(paletteColors: [.white])
            let baseImage = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "GitHub PRs")!
                .withSymbolConfiguration(config)!

            // Create a composite image with more room for badge
            let baseSize: CGFloat = 18
            let badgeSize: CGFloat = 9
            let totalSize = NSSize(width: baseSize + 3, height: baseSize + 3)
            let compositeImage = NSImage(size: totalSize)

            compositeImage.lockFocus()

            // Draw base icon (now with white tint)
            let baseRect = NSRect(x: 0, y: 3, width: baseSize, height: baseSize)
            baseImage.draw(in: baseRect)

            // Draw badge in bottom-right corner
            let badgeRect = NSRect(
                x: totalSize.width - badgeSize - 1,
                y: 0,
                width: badgeSize,
                height: badgeSize
            )

            // Draw red circle badge
            NSColor.systemRed.setFill()
            let badgePath = NSBezierPath(ovalIn: badgeRect)
            badgePath.fill()

            // Draw white exclamation mark in center of badge
            let exclamationMark = "!"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let textSize = exclamationMark.size(withAttributes: attributes)
            let textRect = NSRect(
                x: badgeRect.midX - textSize.width / 2,
                y: badgeRect.midY - textSize.height / 2 + 0.5,
                width: textSize.width,
                height: textSize.height
            )
            exclamationMark.draw(in: textRect, withAttributes: attributes)

            compositeImage.unlockFocus()
            compositeImage.isTemplate = false  // Keep colors (red badge)

            button.image = compositeImage
        } else {
            // Normal icon
            button.image = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "GitHub PRs")
        }
    }

    func showSetupWindow() {
        let setupView = SetupView {
            self.setupWindow?.close()
            self.setupMenuBar()
            Task {
                await PRDataStore.shared.refresh()
            }
            PRDataStore.shared.startAutoRefresh()
        }

        setupWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        setupWindow?.center()
        setupWindow?.setFrameAutosaveName("Setup Window")
        setupWindow?.contentView = NSHostingView(rootView: setupView)
        setupWindow?.title = "GitHub PR Menu Bar Setup"
        setupWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        PRDataStore.shared.stopAutoRefresh()
        stopMonitoringOutsideClicks()
    }
}

// MARK: - NSPopoverDelegate

extension AppDelegate {
    func popoverWillShow(_ notification: Notification) {
        // Start monitoring when popover opens
        startMonitoringOutsideClicks()
    }

    func popoverDidClose(_ notification: Notification) {
        // Stop monitoring when popover closes
        stopMonitoringOutsideClicks()
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        // Don't allow popover to close if a sheet is attached
        // This prevents the popover from being dismissed while the user is interacting with a modal sheet
        if let popoverWindow = popover.contentViewController?.view.window,
           popoverWindow.attachedSheet != nil {
            return false
        }

        // Allow popover to close via all normal mechanisms
        return true
    }

    func popoverDidDetach(_ popover: NSPopover) {
        // Called when the popover is detached (becomes a separate window)
        // Stop monitoring as the popover is no longer anchored to the menu bar
        stopMonitoringOutsideClicks()
    }
}
