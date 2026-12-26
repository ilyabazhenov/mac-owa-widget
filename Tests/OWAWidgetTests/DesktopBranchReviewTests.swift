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

    /// Regression in the default UX compared to main. Assumes automatic paging should
    /// still reveal an otherwise invisible meeting when viewing a day other than today.
    func testPagingToTomorrowByDefaultRevealsItsOnlyMeeting() throws {
        let event = meeting("morning", time(33), time(34))
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: time(24), now: time(20, 16), calendar: utc, events: [event], visibleMinutes: 300
        ))
        XCTAssertTrue(anchor < event.endDate && anchor + 300 * 60 > event.startDate,
                      "Visible interval starts at \(anchor), meeting starts at \(event.startDate)")
    }

    func testCurrentHourChoosesFirstExistingRowAfterHalfHourClockJump() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "Australia/Lord_Howe"))
        // The local clock jumps from 01:59 to 02:30. 02:00 does not exist.
        let now = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 10, day: 4, hour: 2, minute: 45)))
        let slots = TimelineMeetingLayout.makeHourSlots(events: [], sectionDate: now, calendar: local)
        let first = try XCTUnwrap(slots.first { local.component(.hour, from: $0.startDate) == 2 })
        XCTAssertEqual(local.component(.minute, from: first.startDate), 30)
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: now, now: now, calendar: local, mode: .currentHour
        ))
        XCTAssertEqual(anchor, first.startDate)
    }

    func testCurrentHourKeepsTheCorrectOccurrenceOfARepeatedHalfHour() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "Australia/Lord_Howe"))
        let day = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 4, day: 5)))
        // At 02:00 the clock goes back to 01:30. Both samples read 01:45.
        for (elapsed, expected) in [(105, 60), (135, 120)] {
            let now = day.addingTimeInterval(Double(elapsed * 60))
            XCTAssertEqual(local.component(.hour, from: now), 1)
            XCTAssertEqual(local.component(.minute, from: now), 45)
            let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
                sectionDate: now, now: now, calendar: local, mode: .currentHour
            ))
            XCTAssertEqual(anchor, day.addingTimeInterval(Double(expected * 60)))
            XCTAssertEqual(local.timeZone.secondsFromGMT(for: anchor), local.timeZone.secondsFromGMT(for: now))
        }
    }

    func testPagingCorrectsLateMorningMeetingOnceUnlessUserScrolled() throws {
        let event = meeting("morning", time(33), time(34))
        for mode in [TimelineFocus.currentHour, .currentHalfHour, .twoHoursEarlier] {
            var opening = TimelineOpening()
            opening.begin(mode, isToday: true)
            XCTAssertFalse(opening.refreshed(isSyncing: false))
            opening.begin(mode, isToday: false)
            let pending = opening.generation
            var scrolled = opening
            scrolled.userScrolled()
            XCTAssertFalse(scrolled.refreshed(isSyncing: false))
            XCTAssertFalse(opening.refreshed(isSyncing: true))
            XCTAssertTrue(opening.refreshed(isSyncing: false))
            XCTAssertNotEqual(opening.generation, pending)
            let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
                sectionDate: time(24), now: time(20, 16), calendar: utc,
                events: [event], visibleMinutes: 300, mode: mode
            ))
            XCTAssertEqual(anchor, time(32, 30))
            XCTAssertFalse(opening.refreshed(isSyncing: false))
        }
    }
}
