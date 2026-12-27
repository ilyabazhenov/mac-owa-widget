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

    func testInvitationStaysOnScreenWhenFloatingCalendarLeavesTooLittleRoom() {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let size = CGSize(width: 360, height: 400)
        for top in [true, false] {
            let calendar = CGRect(x: 20, y: top ? 352 : 20, width: 360, height: 348)
            let result = AlertPlacement.stackedOrigin(
                preferred: CGPoint(x: 16, y: top ? 304 : 16), size: size, screen: screen,
                neighbours: [calendar], fromTop: top)
            XCTAssertTrue(screen.contains(CGRect(origin: result, size: size)))
        }
    }

    func testStackingChecksAllNeighboursRegardlessOfWindowOrder() {
        let size = CGSize(width: 360, height: 120)
        let a = CGRect(x: 20, y: 60, width: 360, height: 140)
        let b = CGRect(x: 20, y: 205, width: 360, height: 140)
        for neighbours in [[a, b], [b, a]] {
            let result = AlertPlacement.stackedOrigin(
                preferred: CGPoint(x: 16, y: 56), size: size, screen: primary,
                neighbours: neighbours, fromTop: false)
            XCTAssertEqual(result.y, 353)
        }
    }
}
