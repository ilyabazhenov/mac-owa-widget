import AppKit

/// Keeps a window opened from the popover above it. The popover sits at the menu's level (101)
/// and stays open while another window of the app is key, so Quick Look (9) and the save panel
/// (8) came up partly behind it.
@MainActor
enum PopoverCompanion {
    private static var observers: [NSObjectProtocol] = []
    /// The raised window and the level it goes back to.
    private static var raised: (window: NSWindow, level: NSWindow.Level)?

    /// Puts `window` above the popover for as long as the popover is open. Left there, it would
    /// float over every other app's windows and menus.
    static func raise(_ window: NSWindow) {
        lower()
        guard let popover = PostJoinDismissController.shared.registeredPopoverWindow, popover.isVisible, window.level <= popover.level else { return }
        raised = (window, window.level)
        window.level = NSWindow.Level(popover.level.rawValue + 1)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: popover, queue: .main) { [weak popover] _ in
                MainActor.assumeIsolated { if popover?.isVisible != true { lower() } }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: popover, queue: .main) { _ in
                MainActor.assumeIsolated { lower() }
            },
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { lower() }
            },
        ]
    }

    /// Back to the window's own level.
    static func lower() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let raised { raised.window.level = raised.level }
        raised = nil
    }

    /// Runs a save or open panel above the popover.
    static func runModal(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        runModal(panel) { panel.runModal() }
    }

    /// Runs an alert above the popover: behind it, the app would look frozen.
    @discardableResult
    static func runModal(_ alert: NSAlert) -> NSApplication.ModalResponse {
        runModal(alert.window) { alert.runModal() }
    }

    /// A modal session sets the window's level as it starts, so the window is raised from inside
    /// it. A preview raised before gets its place above the popover back afterwards.
    private static func runModal(_ window: NSWindow, _ run: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
        let previous = raised?.window
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated { raise(window) }
        }
        defer {
            lower()
            if let previous, previous.isVisible { raise(previous) }
        }
        return run()
    }
}
