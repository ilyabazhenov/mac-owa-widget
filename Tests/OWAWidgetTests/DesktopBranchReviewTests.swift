import Foundation
import XCTest
@testable import OWAWidget

/// Regression cases from the independent review of d532f33.
/// No network, real calendar, Keychain or user preferences needed.
final class DesktopBranchReviewTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        Date(timeIntervalSince1970: Double(hour * 3600 + minute * 60))
    }

    private func meeting(_ id: String, _ start: Date, _ end: Date) -> CalendarEvent {
        CalendarEvent(id: id, title: id, startDate: start, endDate: end, location: nil,
                      bodyPreview: nil, joinURL: nil, platform: .generic,
                      isAllDay: false, organizer: nil, accountID: UUID(), responseType: .accepted)
    }

    func testBusyIntervalContinuesThroughMidnightWhenNextDayIsCovered() {
        let view = DesktopAgenda(
            events: [meeting("A", time(23), time(24, 30)), meeting("B", time(24, 15), time(25, 30))],
            now: time(23, 45), calendar: utc, coverage: DateInterval(start: time(0), end: time(48)),
            mailEnabled: false, inboxUnread: nil
        )
        XCTAssertEqual(view.meetings.map(\.id), ["A"])
        XCTAssertEqual(view.status, .busyUntil(time(25, 30)))
    }

    func testMergingReminderKeepsHeaderOnTheSameDisplay() {
        let upper = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let lower = CGRect(x: 0, y: -900, width: 1440, height: 900)
        let top = CGPoint(x: 100, y: 180)
        for height: CGFloat in [160, 400] {
            let size = CGSize(width: 360, height: height)
            let origin = AlertPlacement.origin(topLeft: top, size: size, screens: [upper, lower])
            XCTAssertTrue(upper.contains(CGRect(origin: origin, size: size)), "height=\(height), origin=\(origin)")
        }
    }
}
