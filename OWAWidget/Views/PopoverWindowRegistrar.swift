import AppKit
import SwiftUI

extension Notification.Name {
    /// Posted each time the MenuBarExtra popover comes on screen, the first time included.
    ///
    /// SwiftUI keeps the popover's view tree alive between openings, and whether `onAppear`
    /// fires again on reopen depends on the macOS version. Views that must refresh per opening —
    /// the timeline scrolling back to the current hour — listen to this instead.
    static let owaPopoverDidOpen = Notification.Name("OWAWidget.popoverDidOpen")
}

/// Zero-size helper placed in the popover's background. It hands the popover's `NSWindow` to
/// `PostJoinDismissController` once it appears, so the popover can be dismissed after the user
/// joins a meeting, and posts `.owaPopoverDidOpen` each time that window comes on screen.
///
/// Keep MenuBarExtra's placement, including its edge and multi-display adjustments.
struct PopoverWindowRegistrar: NSViewRepresentable {
    func makeNSView(context: Context) -> PopoverWindowRegistrationView {
        PopoverWindowRegistrationView()
    }

    func updateNSView(_ nsView: PopoverWindowRegistrationView, context: Context) {}
}

final class PopoverWindowRegistrationView: NSView {
    /// Last seen visibility, so only a hidden → visible change counts as an opening.
    private var isWindowVisible = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard let window else { return }
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        PostJoinDismissController.shared.registerPopoverWindow(window)
        // MenuBarExtra orders the same window out on close and back in on reopen, which is
        // exactly what the occlusion state reports.
        isWindowVisible = window.occlusionState.contains(.visible)
        if isWindowVisible { checkPlacementAfterOpening() }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowOcclusionStateDidChange(_:)),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
    }

    @objc private func windowOcclusionStateDidChange(_ notification: Notification) {
        guard let window else { return }
        // The prewarm shows the window fully transparent and closes it at once; the occlusion
        // change can arrive after that, and it is no opening.
        let isVisible = window.occlusionState.contains(.visible) && window.isVisible && window.alphaValue > 0
        defer { isWindowVisible = isVisible }
        guard isVisible, !isWindowVisible else { return }
        checkPlacementAfterOpening()
        NotificationCenter.default.post(name: .owaPopoverDidOpen, object: window)
    }

    private func checkPlacementAfterOpening() {
        guard !PopoverPrewarmer.isPrewarming else { return }
        DispatchQueue.main.async { [weak window = self.window] in
            guard let window, window.isVisible, window.alphaValue > 0,
                  !PopoverPrewarmer.isPrewarming, window.windowNumber > 0,
                  let primary = NSScreen.screens.first,
                  let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber))
                    as? [[String: Any]],
                  let bounds = info.first?[kCGWindowBounds as String] as? NSDictionary,
                  let actual = CGRect(dictionaryRepresentation: bounds),
                  PopoverPlacement.needsRepair(actual: actual, expected: window.frame,
                                               primaryTop: primary.frame.maxY) else { return }
            // On macOS 27 WindowServer can draw the panel at (0, 0) even though
            // AppKit still has its correct frame. Setting the same origin is a no-op.
            let origin = window.frame.origin
            window.setFrameOrigin(NSPoint(x: origin.x, y: origin.y + 1))
            window.setFrameOrigin(origin)
            #if DEBUG
            DebugTextLog.append("Reapplied MenuBarExtra origin", to: "popover.log")
            #endif
        }
    }
}

enum PopoverPlacement {
    // WindowServer uses the primary display's top left. AppKit uses its bottom left.
    static func needsRepair(actual: CGRect, expected: CGRect, primaryTop: CGFloat) -> Bool {
        actual.origin == .zero && actual.size == expected.size &&
            (abs(expected.minX) > 1 || abs(primaryTop - expected.maxY) > 1)
    }
}
