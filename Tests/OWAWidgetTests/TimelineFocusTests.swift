import Foundation
import XCTest
@testable import OWAWidget

final class TimelineFocusTests: XCTestCase {
    let midnight = Date(timeIntervalSince1970: 0)
    var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        midnight.addingTimeInterval(Double(hour * 3600 + minute * 60))
    }

    private func meeting(_ start: Date, _ end: Date, declined: Bool = false,
                         cancelled: Bool = false, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: UUID().uuidString, title: "Test", startDate: start, endDate: end,
                      location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                      isAllDay: allDay, organizer: nil, accountID: UUID(),
                      isCancelled: cancelled, responseType: declined ? .declined : .accepted)
    }

    private func anchor(_ mode: TimelineFocus, now: Date, events: [CalendarEvent] = [],
                        day: Date? = nil) -> Date? {
        TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: day ?? now, now: now,
                                                     calendar: utc, events: events, mode: mode)
    }

    func testIssueFourDefaultsToHourContaining1527() {
        let now = time(15, 27)
        XCTAssertEqual(TimelineFocus.defaultMode, .currentHour)
        XCTAssertEqual(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: now, now: now, calendar: utc), time(15))
        XCTAssertEqual(anchor(.twoHoursEarlier, now: now), time(13))
    }

    func testHalfHourBoundariesAndMidnight() {
        XCTAssertEqual(anchor(.currentHour, now: time(15, 59)), time(15))
        XCTAssertEqual(anchor(.currentHalfHour, now: time(15, 29)), time(15))
        XCTAssertEqual(anchor(.currentHalfHour, now: time(15, 30)), time(15, 30))
        XCTAssertEqual(anchor(.currentHalfHour, now: time(23, 59)), time(23, 30))
        XCTAssertEqual(anchor(.twoHoursEarlier, now: time(0, 40)), midnight)
    }

    func testNextMeetingIgnoresEndedCancelledDeclinedAndAllDay() {
        let now = time(10, 5)
        let events = [meeting(time(19), time(20)), meeting(time(9), now),
                      meeting(time(11), time(12), declined: true),
                      meeting(time(12), time(13), cancelled: true),
                      meeting(midnight, time(24), allDay: true),
                      meeting(time(16, 45), time(17))]
        XCTAssertEqual(anchor(.nextMeeting, now: now, events: events), time(16, 30))
    }

    func testOngoingMeetingIncludingOvernightKeepsCurrentSlotVisible() {
        let now = time(8, 41)
        let events = [meeting(time(-1), time(9)), meeting(time(14), time(15))]
        XCTAssertEqual(anchor(.nextMeeting, now: now, events: events), time(8, 30))
        XCTAssertEqual(anchor(.nextMeeting, now: time(9), events: events), time(14))
    }

    func testNoNextMeetingFallsBackToCurrentSlot() {
        XCTAssertEqual(anchor(.nextMeeting, now: time(20, 45)), time(20, 30))
        XCTAssertEqual(anchor(.nextMeeting, now: time(20, 45), events: [meeting(time(24), time(25))]), time(20, 30))
    }

    func testOtherDayUsesFirstMeetingOrSelectedClockPosition() {
        let events = [meeting(time(32, 5), time(33)), meeting(time(40), time(41))]
        let now = time(21, 44)
        XCTAssertEqual(anchor(.nextMeeting, now: now, events: events, day: time(24)), time(32))
        XCTAssertEqual(anchor(.currentHour, now: now, events: events, day: time(24)), time(45))
        XCTAssertEqual(anchor(.currentHalfHour, now: now, events: events, day: time(24)), time(45, 30))
    }

    func testFocusUsesSelectedDisplayZoneForHourAndMeetingDay() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 5 * 3600 + 45 * 60))
        let now = time(9, 42) // 15:27 in the selected zone.
        XCTAssertEqual(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: now, now: now, calendar: local
        ), time(9, 15))
        let tomorrow = meeting(time(18, 15), time(19))
        XCTAssertEqual(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: now, now: now, calendar: local, events: [tomorrow], mode: .nextMeeting
        ), time(9, 15))
    }

    func testRepeatedHourMapsToDistinctRowsAndLateMeetingHasTarget() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let start = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let slots = TimelineMeetingLayout.makeHourSlots(events: [], sectionDate: start, calendar: local)
        XCTAssertEqual(slots.count, 50)
        for hours in [1, 2, 24] {
            let now = start + Double(hours * 3600 + 2400)
            let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
                sectionDate: start, now: now, calendar: local, mode: .currentHalfHour
            ))
            XCTAssertEqual(anchor, start + Double(hours * 3600 + 1800))
            XCTAssertTrue(slots.contains { $0.startDate == anchor })
        }
    }

    func testSpringForwardDoesNotScrollAnHourAheadOrCreateTomorrowRows() throws {
        var local = utc
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let start = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let now = start + 2 * 3600 + 15 * 60
        let slots = TimelineMeetingLayout.makeHourSlots(events: [], sectionDate: start, calendar: local)
        XCTAssertEqual(slots.count, 46)
        XCTAssertEqual(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: now, now: now, calendar: local,
                                                                   mode: .currentHour), start + 2 * 3600)
    }

    func testReadOnlyCalendarDoesNotChangePersonalMeetingFocus() {
        let shared = CalendarEvent(id: "shared", title: "Team", startDate: time(14), endDate: time(15),
                                   location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                                   isAllDay: false, organizer: nil, accountID: UUID(), isReadOnlyCalendar: true)
        XCTAssertEqual(anchor(.nextMeeting, now: time(10), events: [shared]), time(10))
        XCTAssertEqual(anchor(.nextMeeting, now: time(10), events: [shared, meeting(time(16), time(17))]), time(16))
    }

    func testSettingsIndexIncludesControlsButExcludesPickerValues() {
        let keys = SettingsPane.menuBar.searchedKeys
        XCTAssertEqual(TimelineFocus.allCases.count, 4)
        for mode in TimelineFocus.allCases {
            XCTAssertEqual(TimelineFocus(rawValue: mode.rawValue), mode)
            XCTAssertFalse(keys.contains(mode.localizationKey))
        }
        for key in ["desktop.show", "desktop.meetings", "desktop.availability", "desktop.mail", "timeline.focus"] {
            XCTAssertTrue(keys.contains(key))
        }
    }

    func testFreshNonemptyDayReplacesCachedTargetOnce() {
        let now = time(10)
        let cached = meeting(time(18), time(19))
        let earlier = meeting(time(11), time(12))
        var opening = TimelineOpening()
        opening.begin(.nextMeeting)
        let initialGeneration = opening.generation
        XCTAssertEqual(anchor(.nextMeeting, now: now, events: [cached]), time(18))
        XCTAssertFalse(opening.refreshed(isSyncing: true))
        XCTAssertTrue(opening.refreshed(isSyncing: false))
        XCTAssertNotEqual(initialGeneration, opening.generation)
        XCTAssertEqual(anchor(.nextMeeting, now: now, events: [cached, earlier]), time(11))
        XCTAssertFalse(opening.refreshed(isSyncing: false))
    }

    func testLiveScrollCancelsRefreshAndPendingRetriesOnlyForItsOwnCalendar() {
        var main = TimelineOpening()
        main.begin(.nextMeeting)
        var floating = main
        let retry = main.generation
        main.userScrolled()
        XCTAssertNotEqual(main.generation, retry)
        XCTAssertFalse(main.refreshed(isSyncing: false))
        XCTAssertTrue(floating.refreshed(isSyncing: false))
        main.begin(.currentHour)
        XCTAssertFalse(main.refreshed(isSyncing: false))
        main.begin(.nextMeeting)
        XCTAssertTrue(main.refreshed(isSyncing: false))
    }
}
