import Foundation
import XCTest
@testable import OWAWidget

final class AlertPlacementTests: XCTestCase {
    let primary = CGRect(x: 0, y: 40, width: 1440, height: 840)
    let secondary = CGRect(x: -1200, y: 0, width: 1200, height: 900)

    func testMergedReminderKeepsItsHeaderAtSamePoint() {
        let anchor = CGPoint(x: 100, y: 600)
        for height: CGFloat in [100, 230, 380] {
            let point = AlertPlacement.origin(topLeft: anchor, size: CGSize(width: 360, height: height), screens: [primary])
            XCTAssertEqual(point, CGPoint(x: 100, y: 600 - height))
        }
    }

    func testNegativeCoordinatesAndClamping() {
        let point = AlertPlacement.origin(topLeft: CGPoint(x: -1250, y: 980), size: CGSize(width: 360, height: 200),
                                          screens: [primary, secondary])
        XCTAssertEqual(point, CGPoint(x: -1200, y: 700))
    }

    func testRemovedDisplayFallsBackToVisibleSpaceAboveDock() {
        let point = AlertPlacement.origin(topLeft: CGPoint(x: -700, y: 150), size: CGSize(width: 360, height: 200),
                                          screens: [primary])
        XCTAssertEqual(point, CGPoint(x: 0, y: 40))
    }

    func testOversizedPanelKeepsTitleReachable() {
        let point = AlertPlacement.origin(topLeft: CGPoint(x: 1400, y: 100), size: CGSize(width: 360, height: 910),
                                          screens: [primary])
        XCTAssertEqual(point, CGPoint(x: 1080, y: -30))
    }

    func testNoDisplayDuringTransitionPreservesRawPosition() {
        let point = AlertPlacement.origin(topLeft: CGPoint(x: -10, y: 300), size: CGSize(width: 360, height: 200), screens: [])
        XCTAssertEqual(point, CGPoint(x: -10, y: 100))
    }
}
