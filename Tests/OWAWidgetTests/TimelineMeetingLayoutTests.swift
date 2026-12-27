import XCTest
@testable import OWAWidget

final class TimelineMeetingLayoutTests: XCTestCase {
    private var calendar: Calendar!
    private var dayStart: Date!

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        dayStart = Date(timeIntervalSince1970: 1_700_000_000)
    }

    func testScrollAnchorIsTwoHoursBeforeNowSnappedToHalfHour() throws {
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 14 * 60 + 17, to: calendar.startOfDay(for: dayStart)))
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: dayStart, now: now, calendar: calendar, mode: .twoHoursEarlier))
        XCTAssertEqual(calendar.component(.hour, from: anchor), 12)
        XCTAssertEqual(calendar.component(.minute, from: anchor), 0)
    }

    func testScrollAnchorForAnotherDayKeepsTodaysClockPosition() throws {
        // Paging to tomorrow at 14:17 must open tomorrow at 12:00, not at midnight.
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 14 * 60 + 17, to: calendar.startOfDay(for: dayStart)))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dayStart)))
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: tomorrow, now: now, calendar: calendar, mode: .twoHoursEarlier))
        XCTAssertTrue(calendar.isDate(anchor, inSameDayAs: tomorrow))
        XCTAssertEqual(calendar.component(.hour, from: anchor), 12)
    }

    func testScrollAnchorMatchesASlotOfThatDay() throws {
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 9 * 60 + 45, to: calendar.startOfDay(for: dayStart)))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dayStart)))
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: tomorrow, now: now, calendar: calendar, mode: .twoHoursEarlier))
        let slots = TimelineMeetingLayout.makeHourSlots(events: [], sectionDate: tomorrow, calendar: calendar, referenceDate: now)
        XCTAssertTrue(slots.contains { $0.startDate == anchor })
    }

    func testScrollAnchorIdentityMatchesASlotIdentity() throws {
        // The timeline scrolls by identity, not by date: the id it asks for must be one a row has.
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 9 * 60 + 45, to: calendar.startOfDay(for: dayStart)))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dayStart)))
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: tomorrow, now: now, calendar: calendar, mode: .twoHoursEarlier))
        let slots = TimelineMeetingLayout.makeHourSlots(events: [], sectionDate: tomorrow, calendar: calendar, referenceDate: now)
        XCTAssertTrue(slots.map(\.id).contains(DayHourSlot.id(startingAt: anchor)))
    }

    func testScrollAnchorClampsToMidnightEarlyInTheDay() throws {
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 30, to: calendar.startOfDay(for: dayStart)))
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(sectionDate: dayStart, now: now, calendar: calendar, mode: .twoHoursEarlier))
        XCTAssertEqual(anchor, calendar.startOfDay(for: dayStart))
    }

    /// Looking at another day from 20:16: the clock position (18:00) would show an empty evening
    /// and hide the day's only meeting at 16:00.
    func testScrollAnchorForAnotherDayGoesToItsFirstMeetingWhenNoneShows() throws {
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 24 * 60 + 20 * 60 + 16, to: calendar.startOfDay(for: dayStart)))
        let meeting = event(id: "a", startHour: 16, startMinute: 0, endHour: 17, endMinute: 0)
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: dayStart, now: now, calendar: calendar, events: [meeting], visibleMinutes: 300, mode: .twoHoursEarlier
        ))
        XCTAssertEqual(calendar.component(.hour, from: anchor), 15)
        XCTAssertEqual(calendar.component(.minute, from: anchor), 30)
    }

    func testScrollAnchorForAnotherDayStaysWhenAMeetingShows() throws {
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 24 * 60 + 14 * 60, to: calendar.startOfDay(for: dayStart)))
        let early = event(id: "a", startHour: 9, startMinute: 0, endHour: 10, endMinute: 0)
        let inView = event(id: "b", startHour: 13, startMinute: 0, endHour: 14, endMinute: 0)
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: dayStart, now: now, calendar: calendar, events: [early, inView], visibleMinutes: 300, mode: .twoHoursEarlier
        ))
        XCTAssertEqual(calendar.component(.hour, from: anchor), 12)
    }

    func testScrollAnchorTodayKeepsTheClockEvenWithMeetingsOutOfView() throws {
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 20 * 60, to: calendar.startOfDay(for: dayStart)))
        let morning = event(id: "a", startHour: 9, startMinute: 0, endHour: 10, endMinute: 0)
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: dayStart, now: now, calendar: calendar, events: [morning], visibleMinutes: 300, mode: .twoHoursEarlier
        ))
        XCTAssertEqual(calendar.component(.hour, from: anchor), 18)
    }

    func testScrollAnchorIgnoresCardPeekingUnderTheBottomEdge() throws {
        // Anchor 12:00, 300 visible minutes → 12:00–17:00; a meeting at 16:45 shows only its top.
        let now = try XCTUnwrap(calendar.date(byAdding: .minute, value: 24 * 60 + 14 * 60, to: calendar.startOfDay(for: dayStart)))
        let late = event(id: "a", startHour: 16, startMinute: 45, endHour: 17, endMinute: 30)
        let anchor = try XCTUnwrap(TimelineMeetingLayout.scrollAnchorSlotStart(
            sectionDate: dayStart, now: now, calendar: calendar, events: [late], visibleMinutes: 300, mode: .twoHoursEarlier
        ))
        XCTAssertEqual(calendar.component(.hour, from: anchor), 16)
        XCTAssertEqual(calendar.component(.minute, from: anchor), 0)
    }

    func testCreatesFixedHalfHourlySlotsForFullDay() {
        let slots = TimelineMeetingLayout.makeHourSlots(
            events: [],
            sectionDate: dayStart,
            calendar: calendar
        )

        XCTAssertEqual(slots.count, 48)
        XCTAssertEqual(calendar.component(.hour, from: slots.first!.startDate), 0)
        XCTAssertEqual(calendar.component(.minute, from: slots.first!.startDate), 0)
        XCTAssertEqual(calendar.component(.hour, from: slots.last!.startDate), 23)
        XCTAssertEqual(calendar.component(.minute, from: slots.last!.startDate), 30)
        XCTAssertTrue(slots.allSatisfy { $0.items.isEmpty })
    }

    func testPlacesEventIntoFirstIntersectingHalfHourSlot() {
        let events = [
            event(id: "a", startHour: 9, startMinute: 30, endHour: 11, endMinute: 15)
        ]

        let slots = TimelineMeetingLayout.makeHourSlots(
            events: events,
            sectionDate: dayStart,
            calendar: calendar
        )

        XCTAssertEqual(slot(withHour: 9, minute: 0, in: slots)?.items.map(\.event.id), [])
        XCTAssertEqual(slot(withHour: 9, minute: 30, in: slots)?.items.map(\.event.id), ["a"])
        XCTAssertEqual(slot(withHour: 10, minute: 0, in: slots)?.items.map(\.event.id), [])
        XCTAssertEqual(slot(withHour: 11, minute: 0, in: slots)?.items.map(\.event.id), [])
    }

    func testDoesNotIncludeEventWhenItStartsAtSlotEndBoundary() {
        let events = [
            event(id: "a", startHour: 9, startMinute: 0, endHour: 10, endMinute: 0),
        ]

        let slots = TimelineMeetingLayout.makeHourSlots(
            events: events,
            sectionDate: dayStart,
            calendar: calendar
        )

        XCTAssertEqual(slot(withHour: 9, minute: 0, in: slots)?.items.map(\.event.id), ["a"])
        XCTAssertTrue(slot(withHour: 9, minute: 30, in: slots)?.items.isEmpty ?? false)
        XCTAssertTrue(slot(withHour: 10, minute: 0, in: slots)?.items.isEmpty ?? false)
    }

    func testShowsOutOfRangeMeetingInFirstVisibleBoundarySlotOnly() {
        let events = [
            event(id: "a", startHour: 7, startMinute: 30, endHour: 22, endMinute: 30)
        ]

        let slots = TimelineMeetingLayout.makeHourSlots(
            events: events,
            sectionDate: dayStart,
            calendar: calendar
        )

        XCTAssertEqual(slot(withHour: 7, minute: 30, in: slots)?.items.map(\.event.id), ["a"])
        XCTAssertEqual(slot(withHour: 21, minute: 30, in: slots)?.items.map(\.event.id), [])
        XCTAssertTrue(slot(withHour: 22, minute: 0, in: slots)?.items.isEmpty ?? false)
    }

    func testBlockMetricsUseExactDurationAndOffset() {
        let meeting = event(id: "a", startHour: 20, startMinute: 0, endHour: 21, endMinute: 0)
        let gridStart = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: dayStart)!

        let metrics = TimelineMeetingLayout.blockMetrics(
            for: meeting,
            gridStart: gridStart,
            pointsPerMinute: 1,
            verticalGap: 0
        )

        XCTAssertEqual(metrics.topOffset, 180)
        XCTAssertEqual(metrics.height, 60)
    }

    func testBlockMetricsDoNotDependOnLaneForSimultaneousMeetings() {
        let first = event(id: "a", startHour: 17, startMinute: 30, endHour: 18, endMinute: 0)
        let second = event(id: "b", startHour: 17, startMinute: 30, endHour: 18, endMinute: 30)
        let gridStart = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: dayStart)!

        let firstMetrics = TimelineMeetingLayout.blockMetrics(
            for: first,
            gridStart: gridStart,
            pointsPerMinute: 1,
            verticalGap: 0
        )
        let secondMetrics = TimelineMeetingLayout.blockMetrics(
            for: second,
            gridStart: gridStart,
            pointsPerMinute: 1,
            verticalGap: 0
        )

        XCTAssertEqual(firstMetrics.topOffset, secondMetrics.topOffset)
    }

    func testCardFramesAlignSimultaneousMeetingsAndRemoveLaneGap() {
        let first = event(id: "a", startHour: 17, startMinute: 30, endHour: 18, endMinute: 0)
        let second = event(id: "b", startHour: 17, startMinute: 30, endHour: 18, endMinute: 30)
        let gridStart = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: dayStart)!

        let firstFrame = TimelineMeetingLayout.cardFrame(
            for: first,
            laneIndex: 0,
            laneCount: 2,
            gridStart: gridStart,
            leftInset: 66,
            cardAreaWidth: 300,
            laneSpacing: 0,
            pointsPerMinute: 1,
            verticalGap: 0
        )
        let secondFrame = TimelineMeetingLayout.cardFrame(
            for: second,
            laneIndex: 1,
            laneCount: 2,
            gridStart: gridStart,
            leftInset: 66,
            cardAreaWidth: 300,
            laneSpacing: 0,
            pointsPerMinute: 1,
            verticalGap: 0
        )

        XCTAssertEqual(firstFrame.yOffset, secondFrame.yOffset)
        XCTAssertEqual(firstFrame.xOffset + firstFrame.width, secondFrame.xOffset)
        XCTAssertEqual(firstFrame.centerX, 141)
        XCTAssertEqual(firstFrame.centerY, 45)
        XCTAssertEqual(secondFrame.centerX, 291)
        XCTAssertEqual(secondFrame.centerY, 60)
    }

    func testBlockMetricsPreserveSlotStartWithVerticalGap() {
        let meeting = event(id: "a", startHour: 17, startMinute: 30, endHour: 18, endMinute: 0)
        let gridStart = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: dayStart)!

        let metrics = TimelineMeetingLayout.blockMetrics(
            for: meeting,
            gridStart: gridStart,
            pointsPerMinute: 1,
            verticalGap: 8
        )

        XCTAssertEqual(metrics.topOffset, 30)
        XCTAssertEqual(metrics.height, 30)
    }

    func testBlockMetricsHalfHourIsHalfOfHourSlot() {
        let halfHourMeeting = event(id: "a", startHour: 17, startMinute: 0, endHour: 17, endMinute: 30)
        let oneHourMeeting = event(id: "b", startHour: 17, startMinute: 0, endHour: 18, endMinute: 0)
        let gridStart = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: dayStart)!

        let halfHourMetrics = TimelineMeetingLayout.blockMetrics(
            for: halfHourMeeting,
            gridStart: gridStart,
            pointsPerMinute: 1,
            verticalGap: 0
        )
        let oneHourMetrics = TimelineMeetingLayout.blockMetrics(
            for: oneHourMeeting,
            gridStart: gridStart,
            pointsPerMinute: 1,
            verticalGap: 0
        )

        XCTAssertEqual(halfHourMetrics.height, oneHourMetrics.height / 2)
    }

    func testCardFrameClampsLaneAndWidthInputs() {
        let meeting = event(id: "a", startHour: 17, startMinute: 30, endHour: 18, endMinute: 0)
        let gridStart = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: dayStart)!

        let frame = TimelineMeetingLayout.cardFrame(
            for: meeting,
            laneIndex: 99,
            laneCount: 0,
            gridStart: gridStart,
            leftInset: 66,
            cardAreaWidth: -300,
            laneSpacing: -8,
            pointsPerMinute: 1,
            verticalGap: 0
        )

        XCTAssertEqual(frame.xOffset, 66)
        XCTAssertEqual(frame.yOffset, 30)
        XCTAssertEqual(frame.width, 0)
        XCTAssertEqual(frame.height, 30)
    }

    // MARK: - Organizer visibility (timeline cards)

    func testShowsTimelineOrganizerWhenSingleLane() {
        XCTAssertTrue(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 0, laneCount: 1, eventDuration: 30 * 60))
        XCTAssertTrue(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 0, laneCount: 1, eventDuration: 3600))
    }

    func testShowsTimelineOrganizerTreatsZeroLaneCountAsSingleLane() {
        XCTAssertTrue(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 0, laneCount: 0, eventDuration: 30 * 60))
    }

    func testHidesTimelineOrganizerForFirstLaneWhenOverlappingAndShort() {
        XCTAssertFalse(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 0, laneCount: 2, eventDuration: 30 * 60))
        XCTAssertFalse(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 0, laneCount: 3, eventDuration: 3599))
    }

    func testHidesTimelineOrganizerForFirstLaneWhenOverlappingEvenIfLong() {
        XCTAssertFalse(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 0, laneCount: 2, eventDuration: 3600))
    }

    func testShowsTimelineOrganizerForNonFirstLaneWhenOverlappingAndAtLeastOneHour() {
        XCTAssertFalse(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 1, laneCount: 2, eventDuration: 3599))
        XCTAssertTrue(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 1, laneCount: 2, eventDuration: 3600))
        XCTAssertTrue(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 2, laneCount: 3, eventDuration: 3600))
    }

    func testHidesTimelineOrganizerForNonFirstLaneWhenOverlappingButShorterThanOneHour() {
        XCTAssertFalse(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 1, laneCount: 2, eventDuration: 3599))
        XCTAssertFalse(TimelineMeetingLayout.showsTimelineOrganizer(laneIndex: 2, laneCount: 3, eventDuration: 45 * 60))
    }

    private func slot(withHour hour: Int, minute: Int, in slots: [DayHourSlot]) -> DayHourSlot? {
        slots.first {
            calendar.component(.hour, from: $0.startDate) == hour &&
            calendar.component(.minute, from: $0.startDate) == minute
        }
    }

    private func event(
        id: String,
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int
    ) -> CalendarEvent {
        let startDate = calendar.date(
            bySettingHour: startHour,
            minute: startMinute,
            second: 0,
            of: dayStart
        )!
        let endDate = calendar.date(
            bySettingHour: endHour,
            minute: endMinute,
            second: 0,
            of: dayStart
        )!

        return CalendarEvent(
            id: id,
            title: "Event \(id)",
            startDate: startDate,
            endDate: endDate,
            location: nil,
            bodyPreview: nil,
            joinURL: nil,
            platform: .generic,
            isAllDay: false,
            organizer: nil,
            accountID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        )
    }
}
