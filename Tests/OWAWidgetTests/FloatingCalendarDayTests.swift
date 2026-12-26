import Foundation
import XCTest
@testable import OWAWidget

final class FloatingCalendarDayTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 3600)
    var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testArrowLimitsMatchMainCalendar() {
        let first = FloatingCalendarDay(now: now, offset: -9, calendar: utc)
        let last = FloatingCalendarDay(now: now, offset: 45, calendar: utc)
        XCTAssertEqual(first.offset, -7)
        XCTAssertFalse(first.hasPrevious)
        XCTAssertTrue(first.hasNext)
        XCTAssertEqual(last.offset, 30)
        XCTAssertFalse(last.hasNext)
        XCTAssertTrue(last.hasPrevious)
    }

    func testTodayRollsOverWithoutClosingThePanel() {
        let before = FloatingCalendarDay(now: now, offset: 0, calendar: utc)
        let after = FloatingCalendarDay(now: before.interval.end, offset: 0, calendar: utc)
        XCTAssertEqual(after.interval.start, before.interval.end)
    }

    func testOffsetUsesCalendarDayAcrossDaylightSaving() throws {
        var calendar = utc
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12)))
        let day = FloatingCalendarDay(now: date, offset: 1, calendar: calendar)
        XCTAssertEqual(day.interval.duration, 23 * 3600)
        XCTAssertEqual(calendar.component(.hour, from: day.interval.start), 0)
    }

    func testPartialLastDayCannotBeReportedEmpty() {
        let day = FloatingCalendarDay(now: now, offset: 30, calendar: utc)
        XCTAssertFalse(day.fullyCovered(by: nil))
        XCTAssertFalse(day.fullyCovered(by: DateInterval(start: now, end: day.interval.end - 1)))
        XCTAssertTrue(day.fullyCovered(by: day.interval))
    }
}
