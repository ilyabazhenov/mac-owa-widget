import Foundation
import XCTest
@testable import OWAWidget

final class PresentationPrivacyTests: XCTestCase {
    func testModeIsOffByDefaultAndSurvivesRestart() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(PresentationPrivacy.current(in: defaults).enabled)
        defaults.set(true, forKey: PresentationPrivacy.key)
        let relaunched = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertTrue(PresentationPrivacy.current(in: relaunched).enabled)
        defaults.set(false, forKey: PresentationPrivacy.key)
        XCTAssertTrue(PresentationPrivacy.current(in: defaults).permitsNotifications)
    }

    func testPrivateTitleCannotIncludeOriginalContent() {
        let mode = PresentationPrivacy(enabled: true)
        XCTAssertFalse(mode.permitsNotifications)
        XCTAssertEqual(mode.title("A secret\nwith a name", placeholder: "OWA Widget"), "OWA Widget")
    }

    func testNativeSearchAndReaderAreProtectedWithoutDiscardingTheQuery() {
        let query = "internal project"
        let hidden = PresentationPrivacy(enabled: true)
        XCTAssertFalse(hidden.permitsInteraction)
        XCTAssertEqual(hidden.visibleText(query), "")
        let normal = PresentationPrivacy(enabled: false)
        XCTAssertTrue(normal.permitsInteraction)
        XCTAssertEqual(normal.visibleText(query), query)
    }

    func testNormalModePreservesDetails() {
        let mode = PresentationPrivacy(enabled: false)
        XCTAssertTrue(mode.permitsNotifications)
        XCTAssertEqual(mode.title("Daily", placeholder: "OWA Widget"), "Daily")
    }
}
