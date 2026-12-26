import AppKit
import SwiftUI

/// Overlay the title only, never interactive controls. Use global mouse coordinates
/// because the local coordinate space moves under the pointer during a drag.
struct PanelDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> Handle { Handle(frame: .zero) }
    func updateNSView(_ nsView: Handle, context: Context) {}

    final class Handle: NSView {
        private var offset: CGPoint?
        private var moved = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let point = NSEvent.mouseLocation
            offset = CGPoint(x: point.x - window.frame.minX, y: point.y - window.frame.maxY)
            moved = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let offset else { return }
            let point = NSEvent.mouseLocation
            let top = CGPoint(x: point.x - offset.x, y: point.y - offset.y)
            window.setFrameTopLeftPoint(top)
            moved = true
        }

        override func mouseUp(with event: NSEvent) {
            offset = nil
            guard moved, let window else { return }
            moved = false
            let origin = AlertPlacement.origin(
                topLeft: CGPoint(x: window.frame.minX, y: window.frame.maxY),
                size: window.frame.size, screens: NSScreen.screens.map(\.visibleFrame)
            )
            window.setFrameOrigin(origin)
            #if DEBUG
            DebugTextLog.append("Panel moved by user", to: "desktop.log")
            #endif
        }
    }
}
