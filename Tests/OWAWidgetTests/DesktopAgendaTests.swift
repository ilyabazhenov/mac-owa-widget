import Foundation
import XCTest
@testable import OWAWidget

final class DesktopAgendaTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 12 * 3600)
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 0)!
        return result
    }

    private func event(_ id: String, _ start: Double, _ end: Double,
                       declined: Bool = false, allDay: Bool = false, readOnly: Bool = false) -> CalendarEvent {
        CalendarEvent(id: id, title: id, startDate: now + start, endDate: now + end,
                      location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                      isAllDay: allDay, organizer: nil, accountID: UUID(),
                      responseType: declined ? .declined : .accepted, isReadOnlyCalendar: readOnly)
    }

    private func agenda(_ events: [CalendarEvent], mail: Bool = true, count: Int? = 0) -> DesktopAgenda {
        DesktopAgenda(events: events, now: now, calendar: calendar,
                      coverage: calendar.dateInterval(of: .day, for: now), mailEnabled: mail, inboxUnread: count)
    }

    func testBusyEndIncludesOverlappingAndAdjacentMeetingsBeyondVisibleRows() {
        let view = agenda([event("c", 100, 150), event("a", -10, 60), event("b", 50, 100), event("d", 151, 200)])
        XCTAssertEqual(view.meetings.map(\.id), ["a", "b"])
        XCTAssertEqual(view.status, .busyUntil(now + 150))
    }

    func testSkipsEndedOutOfCoverageCancelledDeclinedAllDayAndReadOnly() {
        let view = agenda([event("ended", -20, 0), event("tomorrow", 43200, 43300),
                           event("Canceled: old", 1, 200), event("no", 2, 60, declined: true),
                           event("leave", 1, 100, allDay: true), event("shared", 1, 100, readOnly: true)])
        XCTAssertTrue(view.meetings.isEmpty)
        XCTAssertEqual(view.status, .clear)
    }

    func testFirstFutureStartIsExclusiveEndOfFreeTime() {
        XCTAssertEqual(agenda([event("later", 120, 180), event("first", 60, 110)]).status, .freeUntil(now + 60))
        XCTAssertEqual(agenda([event("starting", 0, 60)]).status, .busyUntil(now + 60))
    }

    func testMissingOrPartialSyncNeverPromisesFreeTime() {
        for range in [nil, DateInterval(start: now, duration: 60)] {
            let view = DesktopAgenda(events: [], now: now, calendar: calendar, coverage: range,
                                     mailEnabled: false, inboxUnread: 5)
            XCTAssertEqual(view.status, .unknown)
        }
    }

    func testMailDisabledOrUnknownNeverShowsCachedCountOrFakeZero() {
        XCTAssertNil(agenda([], mail: false, count: 8).unread)
        XCTAssertNil(agenda([], count: nil).unread)
        XCTAssertEqual(agenda([]).unread, 0)
        XCTAssertEqual(agenda([], count: 8).unread, 8)
    }

    func testDayEndsInDisplayTimeZone() {
        var east = calendar
        east.timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
        let view = DesktopAgenda(events: [event("next", 3600, 4000)], now: now, calendar: east,
                                 coverage: east.dateInterval(of: .day, for: now), mailEnabled: false, inboxUnread: nil)
        XCTAssertEqual(view.status, .clear)
    }

    func testAllSevenSectionCombinationsAreIndependent() {
        for mask in 1...7 {
            let sections = DesktopSections.restored(mask)
            let snapshot = DesktopAgenda(
                events: [event("standup", 60, 120)], now: now, calendar: calendar,
                coverage: calendar.dateInterval(of: .day, for: now), mailEnabled: true,
                inboxUnread: 5, sections: sections
            )
            XCTAssertEqual(snapshot.meetings.map(\.id), mask & 1 == 0 ? [] : ["standup"])
            XCTAssertEqual(snapshot.status, mask & 2 == 0 ? nil : .freeUntil(now + 60))
            XCTAssertEqual(snapshot.unread, mask & 4 == 0 ? nil : 5)
            XCTAssertEqual(sections.rawValue, mask)
        }
    }

    func testWidgetCannotBecomeEmptyAndRecoversInvalidPreferences() {
        for mask in [0, -1, 8, 15] {
            XCTAssertEqual(DesktopSections.restored(mask), .all)
        }
        let mailOnly = DesktopSections.all.setting(.meetings, enabled: false).setting(.availability, enabled: false)
        XCTAssertEqual(mailOnly, .mail)
        XCTAssertEqual(mailOnly.setting(.mail, enabled: false), .mail)
        XCTAssertEqual(mailOnly.setting(.availability, enabled: true), [.mail, .availability])
        XCTAssertLessThan(mailOnly.height, DesktopSections.all.height)
    }

    func testHiddenMeetingTitlesStillContributeToAvailability() {
        let view = DesktopAgenda(events: [event("private", -60, 120)], now: now, calendar: calendar,
                                 coverage: calendar.dateInterval(of: .day, for: now),
                                 mailEnabled: true, inboxUnread: 8, sections: .availability)
        XCTAssertEqual(view.status, .busyUntil(now + 120))
        XCTAssertTrue(view.meetings.isEmpty)
        XCTAssertNil(view.unread)
    }

    func testDisabledMailNeverExposesCachedCountInMailOnlyLayout() {
        let view = DesktopAgenda(events: [event("private", 0, 60)], now: now, calendar: calendar,
                                 coverage: nil, mailEnabled: false, inboxUnread: 8, sections: .mail)
        XCTAssertNil(view.unread)
        XCTAssertNil(view.status)
        XCTAssertTrue(view.meetings.isEmpty)
    }

    func testMeetingsOnlyWithPartialCoverageDoesNotReportEmptyDay() {
        let view = DesktopAgenda(events: [], now: now, calendar: calendar,
                                 coverage: DateInterval(start: now, duration: 60),
                                 mailEnabled: false, inboxUnread: nil, sections: .meetings)
        XCTAssertFalse(view.coversToday)
    }

    private func week(_ events: [CalendarEvent], sections: DesktopSections = .all) -> DesktopAgenda {
        DesktopAgenda(events: events, now: now, calendar: calendar,
                      coverage: DateInterval(start: now, duration: 7 * 86400),
                      mailEnabled: true, inboxUnread: 3, sections: sections)
    }

    func testAfterLastMeetingShowsOnlyEarliestLaterEventWithTodayStillClear() {
        let view = week([event("later", 55000, 55500), event("ended", -5, 0), event("midnight", 43200, 43500)])
        XCTAssertEqual(view.meetings.map(\.id), ["midnight"])
        XCTAssertEqual(view.status, .clear)
        XCTAssertEqual(view.unread, 3)
    }

    func testNextMeetingSkipsEmptyDaysAndUnavailableEvents() {
        let view = week([event("Canceled: old", 44000, 45000), event("declined", 49000, 51000, declined: true),
                         event("holiday", 51000, 60000, allDay: true), event("shared", 61000, 62000, readOnly: true),
                         event("after the weekend", 260000, 261000)])
        XCTAssertEqual(view.meetings.map(\.id), ["after the weekend"])
    }

    func testOngoingMeetingAcrossMidnightPreventsTomorrowFallback() {
        let view = week([event("overnight", -50, 45000), event("tomorrow", 50000, 50100)])
        XCTAssertEqual(view.meetings.map(\.id), ["overnight"])
        XCTAssertEqual(view.status, .busyUntil(now + 45000))
    }

    func testTomorrowIsNotUsedToFillSecondRowOrRevealHiddenMeetings() {
        let next = event("tomorrow", 55000, 56000)
        XCTAssertEqual(week([next, event("today", 10, 20)]).meetings.map(\.id), ["today"])
        XCTAssertTrue(week([next], sections: .availability).meetings.isEmpty)
        XCTAssertEqual(week([next], sections: .meetings).meetings.map(\.id), ["tomorrow"])
    }

    func testFallbackHonorsExclusiveSyncBoundaryAndPartialSync() {
        let next = event("outside", 7 * 86400, 7 * 86400 + 60)
        XCTAssertTrue(week([next]).meetings.isEmpty)
        let partial = DesktopAgenda(events: [event("tomorrow", 50000, 50100)], now: now, calendar: calendar,
                                    coverage: nil, mailEnabled: false, inboxUnread: nil)
        XCTAssertTrue(partial.meetings.isEmpty)
        XCTAssertEqual(partial.status, .unknown)
    }

    func testNextDayStartsAtLocalMidnight() {
        var east = calendar
        east.timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
        let view = DesktopAgenda(events: [event("tomorrow", 3600, 4000), event("later", 5000, 6000)],
                                 now: now, calendar: east, coverage: DateInterval(start: now, duration: 86400),
                                 mailEnabled: false, inboxUnread: nil)
        XCTAssertEqual(view.meetings.map(\.id), ["tomorrow"])
        XCTAssertEqual(view.status, .clear)
    }
}
