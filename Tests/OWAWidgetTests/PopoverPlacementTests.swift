import XCTest
@testable import OWAWidget

final class PopoverPlacementTests: XCTestCase {
    private let corner = CGRect(x: 0, y: 0, width: 420, height: 560)
    private let anchored = CGRect(x: 1220, y: 511, width: 420, height: 560)

    func testRepairsOnlyWindowServerCornerMismatch() {
        XCTAssertTrue(PopoverPlacement.needsRepair(actual: corner, expected: anchored, primaryTop: 1107))
        XCTAssertFalse(PopoverPlacement.needsRepair(actual: corner.offsetBy(dx: 1220, dy: 36),
                                                     expected: anchored, primaryTop: 1107))
        XCTAssertFalse(PopoverPlacement.needsRepair(actual: corner, expected: corner.offsetBy(dx: 0, dy: 547),
                                                     primaryTop: 1107))
        XCTAssertFalse(PopoverPlacement.needsRepair(actual: corner, expected: anchored.insetBy(dx: 1, dy: 0),
                                                     primaryTop: 1107))
    }

    func testLeavesSecondaryDisplayPlacementAlone() {
        let above = anchored.offsetBy(dx: -1500, dy: 1107)
        XCTAssertFalse(PopoverPlacement.needsRepair(actual: corner.offsetBy(dx: -280, dy: -1071),
                                                     expected: above, primaryTop: 1107))
    }
}
