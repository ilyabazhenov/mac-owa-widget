import XCTest
@testable import OWAWidget

final class MeetingConflictsTests: XCTestCase {
    private let account = UUID()
    private let otherAccount = UUID()
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minutes: Int) -> Date { base.addingTimeInterval(TimeInterval(minutes * 60)) }

    private func event(
        _ id: String,
        _ title: String,
        from: Int,
        to: Int,
        account: UUID? = nil,
        response: MeetingResponseType = .accepted,
        cancelled: Bool = false,
        allDay: Bool = false,
        icalUID: String? = nil,
        readOnly: Bool = false,
        organizer: Bool = false
    ) -> CalendarEvent {
        CalendarEvent(
            id: id, title: title, startDate: at(from), endDate: at(to), location: nil, bodyPreview: nil,
            joinURL: nil, platform: .generic, isAllDay: allDay, organizer: "Ирина", accountID: account ?? self.account,
            isCancelled: cancelled, isOrganizer: organizer, responseType: response, changeKey: "ck", icalUID: icalUID,
            isReadOnlyCalendar: readOnly
        )
    }

    private func conflicts(of meeting: CalendarEvent, in events: [CalendarEvent]) -> [String] {
        MeetingConflicts.conflicts(with: DateInterval(start: meeting.startDate, end: meeting.endDate), excluding: meeting, in: events).map(\.id)
    }

    func testTouchingEndsDoNotOverlap() {
        let meeting = event("m", "Ревью", from: 60, to: 120, response: .notResponded)
        let before = event("a", "До", from: 0, to: 60)
        let after = event("b", "После", from: 120, to: 180)
        let inside = event("c", "Внутри", from: 90, to: 100)
        XCTAssertEqual(conflicts(of: meeting, in: [meeting, before, after, inside]), ["c"])
    }

    func testDeclinedCancelledAllDayAndReadOnlyDoNotCount() {
        let meeting = event("m", "Ревью", from: 60, to: 120, response: .notResponded)
        let events = [
            meeting,
            event("declined", "Отказ", from: 60, to: 120, response: .declined),
            event("cancelled", "Отменена", from: 60, to: 120, cancelled: true),
            event("prefix", "Отменено: Синк", from: 60, to: 120),
            event("allday", "Отпуск", from: 0, to: 1440, allDay: true),
            event("subscribed", "Праздник коллеги", from: 60, to: 120, readOnly: true),
        ]
        XCTAssertEqual(conflicts(of: meeting, in: events), [])
    }

    func testTentativeAndUnansweredCount() {
        let meeting = event("m", "Ревью", from: 60, to: 120, response: .notResponded)
        let events = [meeting, event("t", "Под вопросом", from: 70, to: 80, response: .tentative),
                      event("n", "Без ответа", from: 100, to: 130, response: .notResponded)]
        XCTAssertEqual(conflicts(of: meeting, in: events), ["t", "n"])
    }

    func testCopiesOfTheSameMeetingAreNotConflicts() {
        let meeting = event("m", "Ревью целей", from: 60, to: 120, response: .notResponded)
        // The same mailbox added twice: different ids, no UID until details load.
        let copy = event("m-copy", "ревью  целей", from: 60, to: 120, account: otherAccount, response: .notResponded)
        // macOS's copy with a UID, while the Exchange one has none.
        let macCopy = event("ek", "Ревью целей", from: 60, to: 120, account: otherAccount, icalUID: "uid-1")
        // Same UID, another one-off meeting time: still the same meeting.
        let uidTwin = event("uid", "Другое название", from: 90, to: 150, icalUID: "uid-2")
        let withUID = event("m2", "Ревью целей", from: 60, to: 120, response: .notResponded, icalUID: "uid-2")
        XCTAssertEqual(conflicts(of: meeting, in: [meeting, copy, macCopy]), [])
        XCTAssertEqual(conflicts(of: withUID, in: [withUID, uidTwin]), [])
        // Same time, other title: a real clash.
        let other = event("o", "Планёрка", from: 60, to: 120)
        XCTAssertEqual(conflicts(of: meeting, in: [meeting, other]), ["o"])
    }

    // MARK: - Summary

    private var coverage: DateInterval { DateInterval(start: at(-10_000), end: at(40_000)) }

    func testSummaryFreeNeedsCompleteData() {
        let meeting = event("m", "Ревью", from: 60, to: 120, response: .notResponded)
        XCTAssertEqual(MeetingConflictSummary.make(occurrences: [meeting], events: [meeting], coverage: coverage, complete: true), .free)
        XCTAssertNil(MeetingConflictSummary.make(occurrences: [meeting], events: [meeting], coverage: coverage, complete: false))
        // A clash is a clash even when another account failed to sync.
        let other = event("o", "Планёрка", from: 90, to: 150)
        XCTAssertEqual(
            MeetingConflictSummary.make(occurrences: [meeting], events: [meeting, other], coverage: coverage, complete: false),
            .single(title: "Планёрка", start: at(90), end: at(150), tentative: false)
        )
    }

    func testSummaryNothingOutsideCoverageOrForAllDayAndCancelled() {
        let late = event("late", "Ревью", from: 50_000, to: 50_060, response: .notResponded)
        XCTAssertNil(MeetingConflictSummary.make(occurrences: [late], events: [late], coverage: coverage, complete: true))
        XCTAssertNil(MeetingConflictSummary.make(occurrences: [late], events: [late], coverage: nil, complete: true))
        let allDay = event("ad", "Офсайт", from: 0, to: 1440, response: .notResponded, allDay: true)
        XCTAssertNil(MeetingConflictSummary.make(occurrences: [allDay], events: [allDay], coverage: coverage, complete: true))
        let cancelled = event("c", "Ревью", from: 60, to: 120, cancelled: true)
        XCTAssertNil(MeetingConflictSummary.make(occurrences: [cancelled], events: [cancelled], coverage: coverage, complete: true))
    }

    func testSummaryTentativeAndMultiple() {
        let meeting = event("m", "Ревью", from: 60, to: 120, response: .notResponded)
        let tentative = event("t", "Кофе", from: 90, to: 120, response: .tentative)
        XCTAssertEqual(
            MeetingConflictSummary.make(occurrences: [meeting], events: [meeting, tentative], coverage: coverage, complete: true),
            .single(title: "Кофе", start: at(90), end: at(120), tentative: true)
        )
        let a = event("a", "Планёрка", from: 50, to: 70)
        let b = event("b", "Обед", from: 80, to: 90)
        XCTAssertEqual(
            MeetingConflictSummary.make(occurrences: [meeting], events: [meeting, a, b, tentative], coverage: coverage, complete: true),
            .multiple(count: 3, titles: ["Планёрка", "Обед"])
        )
    }

    func testSummarySeries() {
        let occurrences = (0..<4).map { week in
            event("s\(week)", "Синк", from: week * 10_080 + 600, to: week * 10_080 + 630, response: .notResponded)
        }
        XCTAssertEqual(
            MeetingConflictSummary.make(occurrences: occurrences, events: occurrences, coverage: coverage, complete: true),
            .seriesFree(total: 4)
        )
        let clash1 = event("x", "Планёрка", from: 600, to: 660)
        let clash3 = event("y", "Ретро", from: 2 * 10_080 + 610, to: 2 * 10_080 + 620)
        XCTAssertEqual(
            MeetingConflictSummary.make(occurrences: occurrences, events: occurrences + [clash1, clash3], coverage: coverage, complete: true),
            .series(conflicting: 2, total: 4, days: [at(600), at(2 * 10_080 + 600)])
        )
    }

    // MARK: - Text

    func testConflictLines() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let strings = MeetingInvitationLocalization.english
        XCTAssertEqual(strings.conflictLine(.free, calendar: calendar), "Free, no overlaps")
        XCTAssertEqual(strings.conflictLine(.seriesFree(total: 8), calendar: calendar), "Free in all occurrences (8)")
        XCTAssertTrue(strings.conflictLine(.single(title: "Sync", start: at(0), end: at(30), tentative: false), calendar: calendar).hasPrefix("Overlaps: "))
        XCTAssertTrue(strings.conflictLine(.single(title: "Sync", start: at(0), end: at(30), tentative: false), calendar: calendar).hasSuffix(" Sync"))
        XCTAssertEqual(strings.conflictLine(.multiple(count: 3, titles: ["A", "B"]), calendar: calendar), "Overlaps meetings (3): A, B and 1 more")
        XCTAssertEqual(strings.conflictLine(.multiple(count: 2, titles: ["A", "B"]), calendar: calendar), "Overlaps meetings (2): A, B")
        XCTAssertTrue(strings.conflictLine(.series(conflicting: 3, total: 8, days: [at(0), at(10_080)]), calendar: calendar)
            .hasPrefix("Overlaps in occurrences: 3 of 8 — "))
    }

    @MainActor func testRussianStringsExist() {
        let localization = LocalizationService(selectedLanguage: .russian, preferredLanguages: ["ru-RU"])
        let strings = localization.invitationLocalization
        XCTAssertEqual(strings.conflictFree, "Свободно, пересечений нет")
        XCTAssertEqual(strings.conflictLine(.multiple(count: 3, titles: ["А", "Б"])), "Пересекается со встречами (3): А, Б и ещё 1")
    }
}
