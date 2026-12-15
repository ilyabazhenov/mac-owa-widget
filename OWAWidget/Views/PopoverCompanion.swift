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

    /// Runs a save or open panel above the popover. A modal session sets the panel's level as it
    /// starts, so the panel is raised from inside it.
    static func runModal(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated { raise(panel) }
        }
        defer { lower() }
        return panel.runModal()
    }
}
