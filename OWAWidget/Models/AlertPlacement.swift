import Foundation

/// A manually placed panel grows down from the title, even when another reminder
/// is merged into it. If a display disappears, use the closest remaining screen.
enum AlertPlacement {
    static func origin(topLeft: CGPoint, size: CGSize, screens: [CGRect]) -> CGPoint {
        let proposed = CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        // The title stays on the display where the user left it. The midpoint
        // of a growing panel can cross onto the display below.
        let headerY = proposed.maxY - min(1, size.height / 2)
        func distance(_ screen: CGRect) -> CGFloat {
            let dx = max(0, screen.minX - proposed.midX, proposed.midX - screen.maxX)
            let dy = max(0, screen.minY - headerY, headerY - screen.maxY)
            return dx * dx + dy * dy
        }
        guard let screen = screens.min(by: { distance($0) < distance($1) }) else { return proposed.origin }
        let x = max(screen.minX, min(proposed.minX, screen.maxX - size.width))
        let y = min(screen.maxY - size.height, max(screen.minY, proposed.minY))
        return CGPoint(x: x, y: y)
    }
}
