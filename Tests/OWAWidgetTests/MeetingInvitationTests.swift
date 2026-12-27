import XCTest
@testable import OWAWidget

final class MeetingInvitationPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let exchange = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let other = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    /// Far enough out that the rolling-window rule never interferes unless a test is about it.
    private var windowEnd: Date { now.addingTimeInterval(60 * 86_400) }

    private func event(
        _ id: String,
        title: String? = nil,
        hoursFromNow: Double = 24,
        account: UUID? = nil,
        organizer: String? = "Ivan Petrov",
        response: MeetingResponseType = .notResponded,
        isOrganizer: Bool = false,
        isCancelled: Bool = false,
        changeKey: String? = "ck"
    ) -> CalendarEvent {
        let start = now.addingTimeInterval(hoursFromNow * 3600)
        return CalendarEvent(
            id: id,
            title: title ?? id,
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            location: nil,
            bodyPreview: nil,
            joinURL: nil,
            platform: .generic,
            isAllDay: false,
            organizer: organizer,
            accountID: account ?? exchange,
            isCancelled: isCancelled,
            isOrganizer: isOrganizer,
            responseType: response,
            changeKey: changeKey
        )
    }

    private func baselined(_ events: [CalendarEvent]) -> MeetingInvitationTrackerState {
        MeetingInvitationPolicy.diff(
            previous: .empty,
            events: events,
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        ).next
    }

    // MARK: - What counts as an invitation

    func testAwaitingResponseRequiresExchangeMeetingOrganisedBySomeoneElse() {
        XCTAssertTrue(MeetingInvitationPolicy.isAwaitingResponse(event("a"), now: now))
        XCTAssertFalse(MeetingInvitationPolicy.isAwaitingResponse(event("b", response: .accepted), now: now))
        XCTAssertFalse(MeetingInvitationPolicy.isAwaitingResponse(event("c", isOrganizer: true), now: now))
        XCTAssertFalse(MeetingInvitationPolicy.isAwaitingResponse(event("d", response: .organizer), now: now))
        XCTAssertFalse(MeetingInvitationPolicy.isAwaitingResponse(event("e", isCancelled: true), now: now))
        XCTAssertFalse(MeetingInvitationPolicy.isAwaitingResponse(event("f", hoursFromNow: -2), now: now))
    }

    /// Holiday and subscribed calendars synced by macOS report "not responded" for every entry.
    /// Without an Exchange change key there is nothing to answer, so nothing to announce.
    func testReadOnlyCalendarEntriesAreNeverTracked() {
        XCTAssertFalse(MeetingInvitationPolicy.isAwaitingResponse(event("holiday", changeKey: nil), now: now))
    }

    // MARK: - Diff

    func testFirstSyncOfAnAccountIsSilent() {
        let result = MeetingInvitationPolicy.diff(
            previous: .empty,
            events: [event("a"), event("b")],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertTrue(result.alerts.isEmpty)
        XCTAssertEqual(result.next.baselinedAccountIDs, [exchange])
        XCTAssertEqual(Set(result.next.fingerprints.keys), ["a", "b"])
    }

    func testNewUnansweredMeetingRaisesInvitation() throws {
        let previous = baselined([event("a")])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a"), event("new", title: "Planning")],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        let alert = try XCTUnwrap(result.alerts.first)
        XCTAssertEqual(result.alerts.count, 1)
        XCTAssertEqual(alert.change, .invited)
        XCTAssertEqual(alert.eventIDs, ["new"])
        XCTAssertEqual(alert.title, "Planning")
    }

    func testNewMeetingAlreadyAnsweredOrOwnIsNotAnnounced() {
        let previous = baselined([])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("accepted", response: .accepted), event("mine", isOrganizer: true)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertTrue(result.alerts.isEmpty)
    }

    /// A freshly added account brings its whole calendar at once; none of it is news.
    func testNewlyAddedAccountIsBaselinedSilently() {
        let previous = baselined([event("a")])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a"), event("x", account: other)],
            refreshedAccountIDs: [exchange, other],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertTrue(result.alerts.isEmpty)
        XCTAssertEqual(result.next.baselinedAccountIDs, [exchange, other])
    }

    /// Meetings kept from an account that failed to sync are compared against nothing new: they
    /// must not be reported just because they are in the list.
    func testAccountNotRefreshedRaisesNothing() {
        let previous = MeetingInvitationTrackerState(baselinedAccountIDs: [exchange, other], fingerprints: [:])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("x", account: other)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertTrue(result.alerts.isEmpty)
        XCTAssertNotNil(result.next.fingerprints["x"])
    }

    func testMovedMeetingRaisesRescheduleWithPreviousTime() throws {
        let original = event("a", hoursFromNow: 24, response: .accepted)
        let previous = baselined([original])
        let moved = event("a", hoursFromNow: 26, response: .accepted)

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [moved],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        let alert = try XCTUnwrap(result.alerts.first)
        XCTAssertEqual(alert.change, .rescheduled(previousStart: original.startDate, previousEnd: original.endDate))
        XCTAssertEqual(alert.startDate, moved.startDate)
    }

    func testDeclinedMeetingMovingIsIgnored() {
        let previous = baselined([event("a", response: .declined)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a", hoursFromNow: 30, response: .declined)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertTrue(result.alerts.isEmpty)
    }

    func testCancellationIsReportedOnce() {
        let previous = baselined([event("a", response: .accepted)])
        let cancelled = event("a", response: .accepted, isCancelled: true)

        let first = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [cancelled],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )
        let second = MeetingInvitationPolicy.diff(
            previous: first.next,
            events: [cancelled],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(first.alerts.map(\.change), [.cancelled])
        XCTAssertTrue(second.alerts.isEmpty)
    }

    /// Exchange's own "Canceled:" subject prefix counts too — older servers set only that.
    func testCancellationBySubjectPrefixIsReported() {
        let previous = baselined([event("a", title: "Sync", response: .accepted)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a", title: "Отменено: Sync", response: .accepted)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.alerts.map(\.change), [.cancelled])
    }

    /// An invitation the user never accepted was never in their plans: its cancellation is noise.
    func testCancellationOfUnansweredInvitationIsSilentAndLeavesBadge() {
        let previous = baselined([])
        let invited = MeetingInvitationPolicy.diff(
            previous: previous, events: [event("a", title: "Test")], refreshedAccountIDs: [exchange], windowEnd: windowEnd, now: now
        )
        let cancelled = MeetingInvitationPolicy.diff(
            previous: invited.next,
            events: [event("a", title: "Отменено: Test", isCancelled: true)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(invited.next.unhandledEventIDs, ["a"])
        XCTAssertTrue(cancelled.alerts.isEmpty)
        XCTAssertTrue(cancelled.next.unhandledEventIDs.isEmpty)
    }

    /// Exchange may reset the answer on the cancelled item; the answer recorded at the previous
    /// sync is what counts.
    func testCancellationOfAcceptedMeetingIsReportedEvenIfAnswerWasReset() {
        let previous = baselined([event("a", response: .tentative)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a", isCancelled: true)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.alerts.map(\.change), [.cancelled])
    }

    func testCancelledTitleLosesExchangePrefix() {
        let previous = baselined([event("a", title: "Sync", response: .accepted)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a", title: "Отменено: Sync", response: .accepted)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.alerts.first?.title, "Sync")
        XCTAssertEqual(MeetingInvitationPolicy.displayTitle(of: event("b", title: "Canceled: Review")), "Review")
        XCTAssertEqual(MeetingInvitationPolicy.displayTitle(of: event("c", title: "Отменено:")), "Отменено:")
    }

    func testInvitationsComeBeforeUpdatesRegardlessOfTime() {
        let previous = baselined([event("moved", hoursFromNow: 2, response: .accepted), event("gone", hoursFromNow: 1, response: .accepted)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [
                event("gone", hoursFromNow: 1, response: .accepted, isCancelled: true),
                event("moved", hoursFromNow: 3, response: .accepted),
                event("new", hoursFromNow: 48),
            ],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.alerts.map(\.representativeEventID), ["new", "moved", "gone"])
    }

    func testFingerprintWrittenBeforeCommitmentFieldStillDecodes() throws {
        let legacy = #"{"startDate":0,"endDate":1,"isCancelled":false}"#.data(using: .utf8)!
        let fingerprint = try JSONDecoder().decode(MeetingInvitationFingerprint.self, from: legacy)
        XCTAssertFalse(fingerprint.wasCommitted)
    }

    func testSameInvitationIsNotRepeatedOnNextSync() {
        let previous = baselined([])
        let invite = event("new")
        let first = MeetingInvitationPolicy.diff(previous: previous, events: [invite], refreshedAccountIDs: [exchange], windowEnd: windowEnd, now: now)
        let second = MeetingInvitationPolicy.diff(previous: first.next, events: [invite], refreshedAccountIDs: [exchange], windowEnd: windowEnd, now: now)

        XCTAssertEqual(first.alerts.count, 1)
        XCTAssertTrue(second.alerts.isEmpty)
    }

    func testPastMeetingsAreDroppedFromState() {
        let result = MeetingInvitationPolicy.diff(
            previous: .empty,
            events: [event("past", hoursFromNow: -3), event("future")],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(Set(result.next.fingerprints.keys), ["future"])
    }

    // MARK: - Rolling sync window

    /// The window moves forward every day and uncovers the next occurrence of every series. That
    /// occurrence has a fresh identifier but nobody just sent it.
    func testOccurrenceEnteringTheWindowIsNotAnInvitation() {
        let firstEnd = now.addingTimeInterval(30 * 86_400)
        let first = MeetingInvitationPolicy.diff(
            previous: .empty,
            events: [event("w1", title: "Weekly", hoursFromNow: 24 * 27)],
            refreshedAccountIDs: [exchange],
            windowEnd: firstEnd,
            now: now
        )
        let nextDay = now.addingTimeInterval(86_400)
        let second = MeetingInvitationPolicy.diff(
            previous: first.next,
            events: [
                event("w1", title: "Weekly", hoursFromNow: 24 * 27),
                event("w2", title: "Weekly", hoursFromNow: 24 * 30 + 12),
            ],
            refreshedAccountIDs: [exchange],
            windowEnd: nextDay.addingTimeInterval(30 * 86_400),
            now: nextDay
        )

        XCTAssertTrue(second.alerts.isEmpty)
        XCTAssertNotNil(second.next.fingerprints["w2"], "recorded, so it is known from now on")
        XCTAssertTrue(second.next.unhandledEventIDs.isEmpty)
    }

    func testInvitationInsideThePreviousWindowIsStillAnnounced() {
        let firstEnd = now.addingTimeInterval(30 * 86_400)
        let first = MeetingInvitationPolicy.diff(
            previous: .empty, events: [], refreshedAccountIDs: [exchange], windowEnd: firstEnd, now: now
        )
        let second = MeetingInvitationPolicy.diff(
            previous: first.next,
            events: [event("new", hoursFromNow: 24 * 29)],
            refreshedAccountIDs: [exchange],
            windowEnd: firstEnd.addingTimeInterval(300),
            now: now.addingTimeInterval(300)
        )

        XCTAssertEqual(second.alerts.map(\.eventIDs), [["new"]])
    }

    /// A pass that did not reach Exchange must not move Exchange's boundary.
    func testWindowBoundaryMovesOnlyForRefreshedAccounts() {
        let exchangeEnd = now.addingTimeInterval(30 * 86_400)
        let previous = MeetingInvitationTrackerState(
            baselinedAccountIDs: [exchange, other],
            windowEndByAccount: [exchange: exchangeEnd]
        )

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [],
            refreshedAccountIDs: [other],
            windowEnd: exchangeEnd.addingTimeInterval(86_400),
            now: now
        )

        XCTAssertEqual(result.next.windowEndByAccount[exchange], exchangeEnd)
        XCTAssertEqual(result.next.windowEndByAccount[other], exchangeEnd.addingTimeInterval(86_400))
    }

    // MARK: - Unhandled invitations (badge)

    func testAnnouncedInvitationJoinsBadgeAndLeavesOnceAnswered() {
        let previous = baselined([event("old")])
        let first = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("old"), event("new")],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )
        let answered = MeetingInvitationPolicy.diff(
            previous: first.next,
            events: [event("old"), event("new", response: .accepted)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(first.next.unhandledEventIDs, ["new"])
        XCTAssertTrue(answered.next.unhandledEventIDs.isEmpty)
    }

    func testCancelledAndAnsweredMovesDoNotJoinBadge() {
        let previous = baselined([event("a", response: .accepted), event("b", response: .accepted)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a", hoursFromNow: 30, response: .accepted), event("b", response: .accepted, isCancelled: true)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.alerts.count, 2)
        XCTAssertTrue(result.next.unhandledEventIDs.isEmpty)
    }

    /// Exchange resets the answer when a meeting moves; that one needs an answer again.
    func testMovedMeetingAwaitingAnswerJoinsBadge() {
        let previous = baselined([event("a", response: .accepted)])

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: [event("a", hoursFromNow: 30)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.next.unhandledEventIDs, ["a"])
    }

    func testStateWrittenBeforeBadgeExistedStillDecodes() throws {
        let legacy = #"{"baselinedAccountIDs":[],"fingerprints":{}}"#.data(using: .utf8)!
        let state = try JSONDecoder().decode(MeetingInvitationTrackerState.self, from: legacy)
        XCTAssertTrue(state.unhandledEventIDs.isEmpty)
    }

    func testMenuBarLabelCarriesInvitationCount() {
        XCTAssertEqual(MenuBarLabelView.composedLabel("18m", pendingInvitations: 0), "18m")
        XCTAssertEqual(MenuBarLabelView.composedLabel("18m", pendingInvitations: 2), "18m \u{2709}\u{FE0E}2")
        XCTAssertEqual(MenuBarLabelView.composedLabel(nil, pendingInvitations: 3), "\u{2709}\u{FE0E}3")
    }

    // MARK: - Series folding

    func testOccurrencesOfOneSeriesFoldIntoOneAlert() throws {
        let previous = baselined([])
        let occurrences = [
            event("w1", title: "Weekly", hoursFromNow: 24),
            event("w2", title: "Weekly", hoursFromNow: 24 * 8),
            event("w3", title: "Weekly", hoursFromNow: 24 * 15),
        ]

        let result = MeetingInvitationPolicy.diff(
            previous: previous,
            events: occurrences.reversed() + [event("solo", title: "Review", hoursFromNow: 48)],
            refreshedAccountIDs: [exchange],
            windowEnd: windowEnd,
            now: now
        )

        XCTAssertEqual(result.alerts.count, 2)
        let weekly = try XCTUnwrap(result.alerts.first { $0.title == "Weekly" })
        XCTAssertEqual(weekly.eventIDs, ["w1", "w2", "w3"])
        XCTAssertEqual(weekly.startDate, occurrences[0].startDate)
    }

    func testSameSubjectFromDifferentOrganisersDoesNotFold() {
        let groups = MeetingInvitationPolicy.pendingGroups(
            in: [event("a", title: "Sync", organizer: "Anna"), event("b", title: "Sync", organizer: "Boris")],
            now: now
        )

        XCTAssertEqual(groups.count, 2)
    }

    func testPendingGroupsSkipAnsweredMeetings() {
        let groups = MeetingInvitationPolicy.pendingGroups(
            in: [event("a"), event("b", response: .tentative), event("c", response: .declined)],
            now: now
        )

        XCTAssertEqual(groups.map(\.representative.id), ["a"])
    }

    // MARK: - Panel title

    func testPanelTitleDependsOnWhatIsShown() {
        let loc = MeetingInvitationLocalization.english
        let invite = MeetingInvitationAlert(
            change: .invited, eventIDs: ["a"], accountID: exchange, title: "A",
            organizer: nil, startDate: now, endDate: now, isAllDay: false
        )
        let cancelled = MeetingInvitationAlert(
            change: .cancelled, eventIDs: ["b"], accountID: exchange, title: "B",
            organizer: nil, startDate: now, endDate: now, isAllDay: false
        )

        XCTAssertEqual(loc.title(for: [invite]), "New invitation")
        XCTAssertEqual(loc.title(for: [invite, invite]), "New invitations · 2")
        XCTAssertEqual(loc.title(for: [invite, cancelled]), "Calendar changes")
    }

    private func zone(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private func moscow(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        zone("Europe/Moscow").date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }

    /// The weekday-and-date label as the panel formats it, without pinning one ICU release's output.
    private func dayLabel(_ date: Date, locale: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    func testDateLineNamesTodayAndTomorrowByCalendarDay() {
        let loc = MeetingInvitationLocalization.english
        let calendar = zone("Europe/Moscow")
        let now = moscow(6, 12)
        func line(_ start: Date, allDay: Bool = false) -> String {
            loc.dateLine(start: start, end: start.addingTimeInterval(3600), isAllDay: allDay, now: now, calendar: calendar)
        }

        XCTAssertTrue(line(moscow(6, 23, 30)).hasPrefix("Today · "))
        // Less than 24 hours away, but on the next calendar day.
        XCTAssertTrue(line(moscow(7, 0, 30)).hasPrefix("Tomorrow · "))
        XCTAssertEqual(line(moscow(7, 0), allDay: true), "Tomorrow · All day")
        let later = moscow(14, 15)
        XCTAssertTrue(line(later).hasPrefix(dayLabel(later, locale: "en", calendar: calendar) + " · "))
    }

    func testDateLineCountsDaysInDisplayTimeZone() {
        let loc = MeetingInvitationLocalization.english
        // 23:00 in Moscow on the 6th is already 05:00 on the 7th in Tokyo.
        let start = moscow(6, 23)
        func line(in identifier: String) -> String {
            loc.dateLine(start: start, end: start.addingTimeInterval(3600), isAllDay: false, now: moscow(6, 12), calendar: zone(identifier))
        }

        XCTAssertTrue(line(in: "Europe/Moscow").hasPrefix("Today · "))
        XCTAssertTrue(line(in: "Asia/Tokyo").hasPrefix("Tomorrow · "))
    }

    @MainActor
    func testRescheduledLineInRussianKeepsPreviousDayLowercase() {
        let loc = LocalizationService(selectedLanguage: .russian, preferredLanguages: ["en-US"]).invitationLocalization
        let calendar = zone("Europe/Moscow")
        func moved(from previous: Date, to start: Date) -> [String] {
            let alert = MeetingInvitationAlert(
                change: .rescheduled(previousStart: previous, previousEnd: previous.addingTimeInterval(3600)),
                eventIDs: ["a"], accountID: exchange, title: "A",
                organizer: nil, startDate: start, endDate: start.addingTimeInterval(3600), isAllDay: false
            )
            return loc.detailLine(for: alert, now: moscow(6, 12), calendar: calendar).components(separatedBy: "\n")
        }

        XCTAssertEqual(moved(from: moscow(6, 15), to: moscow(7, 15)), [
            "Завтра · 15:00–16:00",
            "было: сегодня · 15:00–16:00",
        ])

        let farAway = moscow(14, 11)
        let farLabel = dayLabel(farAway, locale: "ru", calendar: calendar).lowercased(with: Locale(identifier: "ru"))
        XCTAssertEqual(moved(from: farAway, to: moscow(6, 15)), [
            "Сегодня · 15:00–16:00",
            "было: \(farLabel) · 11:00–12:00",
        ])
    }
}

@MainActor
final class MeetingInvitationTrackerTests: XCTestCase {
    private var directory: URL!
    private var secureStore: SecureStore!
    private let account = UUID()

    override func setUp() {
        super.setUp()
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("invitation-tracker-tests-\(UUID().uuidString)", isDirectory: true)
        secureStore = SecureStore(directory: directory, keyProvider: InMemorySecureStoreKeyProvider())
    }

    override func tearDown() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        super.tearDown()
    }

    private let start = Date().addingTimeInterval(86_400)

    private func invite(_ id: String) -> CalendarEvent {
        return CalendarEvent(
            id: id, title: id, startDate: start, endDate: start.addingTimeInterval(1800),
            location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
            isAllDay: false, organizer: "Org", accountID: account, changeKey: "ck"
        )
    }

    /// An invitation that arrives while the app is closed must still be reported after relaunch.
    func testStateSurvivesRelaunch() {
        let first = MeetingInvitationTracker(secureStore: secureStore)
        XCTAssertTrue(first.process(events: [invite("a")], refreshedAccountIDs: [account], windowEnd: Date().addingTimeInterval(60 * 86_400), now: Date()).isEmpty)

        let relaunched = MeetingInvitationTracker(secureStore: secureStore)
        let alerts = relaunched.process(events: [invite("a"), invite("b")], refreshedAccountIDs: [account], windowEnd: Date().addingTimeInterval(60 * 86_400), now: Date())

        XCTAssertEqual(alerts.map(\.eventIDs), [["b"]])
    }

    func testResetStartsAFreshSilentBaseline() {
        let tracker = MeetingInvitationTracker(secureStore: secureStore)
        _ = tracker.process(events: [invite("a")], refreshedAccountIDs: [account], windowEnd: Date().addingTimeInterval(60 * 86_400), now: Date())

        tracker.reset()
        let afterReset = tracker.process(events: [invite("a"), invite("b")], refreshedAccountIDs: [account], windowEnd: Date().addingTimeInterval(60 * 86_400), now: Date())

        XCTAssertTrue(afterReset.isEmpty)
    }
}

/// End to end through `CalendarService`: sync → tracker → panel.
@MainActor
final class CalendarServiceInvitationTests: XCTestCase {
    private actor MutableProvider: CalendarProvider {
        nonisolated let account: CalendarAccount
        private var events: [CalendarEvent] = []

        init(account: CalendarAccount) { self.account = account }

        func set(_ events: [CalendarEvent]) { self.events = events }
        func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] { events }
        func validateCredentials() async throws {}
        func removeMeeting(_ event: CalendarEvent, mode: MeetingRemovalMode, message: String) async throws {
            events.removeAll { $0.id == event.id }
        }
    }

    private final class InMemoryTracker: MeetingInvitationTracking {
        private var state = MeetingInvitationTrackerState.empty
        func process(events: [CalendarEvent], refreshedAccountIDs: Set<UUID>, windowEnd: Date, now: Date) -> [MeetingInvitationAlert] {
            let result = MeetingInvitationPolicy.diff(previous: state, events: events, refreshedAccountIDs: refreshedAccountIDs, windowEnd: windowEnd, now: now)
            state = result.next
            return result.alerts
        }
        var unhandledEventIDs: Set<String> { state.unhandledEventIDs }
        func refreshUnhandled(events: [CalendarEvent], now: Date) {
            state.unhandledEventIDs = MeetingInvitationPolicy.stillUnhandled(state.unhandledEventIDs, in: events, now: now)
        }
        func dismiss(eventIDs: [String]) { state.unhandledEventIDs.subtract(eventIDs) }
        private(set) var resetCount = 0
        func reset() { state = .empty; resetCount += 1 }
    }

    private final class RecordingPresenter: MeetingInvitationAlertPresenting {
        private(set) var presented: [[MeetingInvitationAlert]] = []
        private(set) var dismissCount = 0
        func present(_ alerts: [MeetingInvitationAlert], events: [CalendarEvent], localization: MeetingInvitationLocalization, sound: MeetingReminderSound) {
            presented.append(alerts)
        }
        func reconcile(with events: [CalendarEvent]) {}
        func discardAlerts(for accountID: UUID) {}
        func dismissAll() { dismissCount += 1 }
    }

    private final class NullCache: EventCacheStoring {
        func load() -> EventCacheSnapshot? { nil }
        func save(_ snapshot: EventCacheSnapshot) {}
        func clear() {}
    }

    private let enabledKey = "invitationAlertsEnabled"
    private let badgeKey = "invitationMenuBarBadgeEnabled"
    private let popoverSectionKey = "invitationPopoverSectionEnabled"
    private var savedFlags: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in [enabledKey, badgeKey, popoverSectionKey] {
            savedFlags[key] = UserDefaults.standard.object(forKey: key)
        }
    }

    override func tearDown() {
        for key in [enabledKey, badgeKey, popoverSectionKey] {
            if let value = savedFlags[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    private let start = Date().addingTimeInterval(86_400)

    private func invite(_ id: String, accountID: UUID) -> CalendarEvent {
        return CalendarEvent(
            id: id, title: id, startDate: start, endDate: start.addingTimeInterval(1800),
            location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
            isAllDay: false, organizer: "Org", accountID: accountID, changeKey: "ck"
        )
    }

    private func makeService(provider: MutableProvider, presenter: RecordingPresenter) -> CalendarService {
        CalendarService(
            providers: [provider],
            eventCacheStore: NullCache(),
            notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(),
            invitationTracker: InMemoryTracker(),
            invitationAlerts: presenter,
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
    }

    func testAccountRemovalDropsPendingReplyAndIgnoresLateFailureOrSuccess() async throws {
        for fail in [true, false] {
            let controller = MeetingInvitationAlertController()
            defer { controller.dismissAll() }
            let owner = UUID()
            let other = UUID()
            let events = [invite("old", accountID: owner), invite("keep", accountID: other)]
            let alerts = events.map {
                MeetingInvitationAlert(change: .invited, eventIDs: [$0.id], accountID: $0.accountID,
                                       title: $0.title, organizer: $0.organizer, startDate: $0.startDate,
                                       endDate: $0.endDate, isAllDay: false)
            }
            controller.present(alerts, events: events, localization: .english, sound: .none)
            let row = try XCTUnwrap(controller.rows.first)
            var completed = false
            controller.onRespond = { _, _, _ in
                defer { completed = true }
                if fail { throw URLError(.notConnectedToInternet) }
                return false
            }
            controller.respond(row, action: .accept)
            XCTAssertNotNil(controller.rows.first?.sendingAction)
            controller.discardAlerts(for: owner)
            XCTAssertEqual(controller.rows.map(\.alert.accountID), [other])
            // An identically named replacement must not receive the old result or timer.
            controller.present([alerts[0]], events: events, localization: .english, sound: .none)
            for _ in 0..<100 where !completed { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(completed)
            XCTAssertTrue(controller.rows.allSatisfy { $0.result == nil && $0.errorMessage == nil })
            controller.discardAlerts(for: other)
            controller.discardAlerts(for: owner)
            XCTAssertTrue(controller.rows.isEmpty)
        }
    }

    /// The app builds the panel itself (`invitationAlerts: nil`). Its buttons only work if that
    /// panel, not just an injected one, gets the RSVP, open and hide handlers.
    func testDefaultPanelIsWiredToTheService() throws {
        let service = CalendarService(
            providers: [],
            eventCacheStore: NullCache(),
            notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(),
            invitationTracker: InMemoryTracker(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        let controller = try XCTUnwrap(service.invitationAlerts as? MeetingInvitationAlertController)
        XCTAssertNotNil(controller.onRespond)
        XCTAssertNotNil(controller.onOpen)
        XCTAssertNotNil(controller.onHide)
    }

    func testNewInvitationAfterBaselineReachesThePanel() async {
        UserDefaults.standard.set(true, forKey: enabledKey)
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let provider = MutableProvider(account: account)
        let presenter = RecordingPresenter()
        let service = makeService(provider: provider, presenter: presenter)

        await provider.set([invite("a", accountID: account.id)])
        await service.performSyncForTests()
        await provider.set([invite("a", accountID: account.id), invite("b", accountID: account.id)])
        await service.performSyncForTests()

        XCTAssertEqual(presenter.presented.map { $0.map(\.eventIDs) }, [[["b"]]])
        // Only the new invitation counts: "a" was already on the calendar when tracking started.
        XCTAssertEqual(service.pendingInvitationGroups.map(\.representative.id), ["b"])

        service.dismissInvitations(eventIDs: ["b"])
        XCTAssertTrue(service.pendingInvitationGroups.isEmpty)
    }

    /// An invitation declined through the MCP server leaves the panel list and the ✉︎N count at
    /// once, not after a sync that may fail.
    func testRemovedInvitationLeavesTheListAtOnce() async throws {
        UserDefaults.standard.set(true, forKey: enabledKey)
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let provider = MutableProvider(account: account)
        let service = makeService(provider: provider, presenter: RecordingPresenter())
        await provider.set([invite("a", accountID: account.id)])
        await service.performSyncForTests()
        await provider.set([invite("a", accountID: account.id), invite("b", accountID: account.id)])
        await service.performSyncForTests()
        let invitation = try XCTUnwrap(service.events.first { $0.id == "b" })

        try await service.removeMeeting(invitation, mode: .decline)

        XCTAssertTrue(service.pendingInvitationGroups.isEmpty)
        XCTAssertFalse(service.events.contains { $0.id == "b" })
    }

    func testMenuBarBadgeCanBeTurnedOffWithoutLosingTheList() async {
        UserDefaults.standard.set(true, forKey: enabledKey)
        UserDefaults.standard.set(false, forKey: badgeKey)
        UserDefaults.standard.set(true, forKey: popoverSectionKey)
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let provider = MutableProvider(account: account)
        let presenter = RecordingPresenter()
        let service = makeService(provider: provider, presenter: presenter)

        await provider.set([])
        await service.performSyncForTests()
        await provider.set([invite("b", accountID: account.id)])
        await service.performSyncForTests()

        XCTAssertEqual(presenter.presented.count, 1)
        XCTAssertEqual(service.popoverInvitationGroups.count, 1)
        XCTAssertEqual(service.menuBarInvitationCount, 0)
    }

    func testPopoverSectionIsOffByDefaultAndTakesTheBadgeWithIt() async {
        UserDefaults.standard.set(true, forKey: enabledKey)
        UserDefaults.standard.set(true, forKey: badgeKey)
        UserDefaults.standard.removeObject(forKey: popoverSectionKey)
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let provider = MutableProvider(account: account)
        let presenter = RecordingPresenter()
        let service = makeService(provider: provider, presenter: presenter)

        await provider.set([])
        await service.performSyncForTests()
        await provider.set([invite("b", accountID: account.id)])
        await service.performSyncForTests()

        XCTAssertEqual(presenter.presented.count, 1)
        XCTAssertEqual(service.pendingInvitationGroups.count, 1)
        XCTAssertTrue(service.popoverInvitationGroups.isEmpty)
        XCTAssertEqual(service.menuBarInvitationCount, 0)

        UserDefaults.standard.set(true, forKey: popoverSectionKey)
        XCTAssertEqual(service.popoverInvitationGroups.count, 1)
        XCTAssertEqual(service.menuBarInvitationCount, 1)
    }

    func testDisabledFeatureStaysSilentAndHidesBadge() async {
        UserDefaults.standard.set(false, forKey: enabledKey)
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let provider = MutableProvider(account: account)
        let presenter = RecordingPresenter()
        let service = makeService(provider: provider, presenter: presenter)

        await provider.set([invite("a", accountID: account.id)])
        await service.performSyncForTests()
        await provider.set([invite("a", accountID: account.id), invite("b", accountID: account.id)])
        await service.performSyncForTests()

        XCTAssertTrue(presenter.presented.isEmpty)
        XCTAssertTrue(service.pendingInvitationGroups.isEmpty)
    }

    /// Settings apply each change at once: a switch flipped off and back on must not wipe the
    /// comparison state, or the invitations that came meanwhile would be recorded silently.
    func testTurningFeatureOffForgetsTheTrackerOnlyIfItStaysOff() async throws {
        let (service, tracker) = makeServiceWithTracker()
        service.invitationTrackerResetDelay = .milliseconds(100)

        setInvitationAlerts(false, on: service)
        setInvitationAlerts(true, on: service)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(tracker.resetCount, 0, "flipped back on within the delay: state kept")

        setInvitationAlerts(false, on: service)
        try await waitUntil { tracker.resetCount == 1 }
        XCTAssertEqual(tracker.resetCount, 1, "stayed off: state forgotten")
    }

    /// Off, on and off again: the delay counts from the last switch-off, so the reset pending
    /// from the first one must not fire while the switch is off only briefly the second time.
    func testOnlyTheLastSwitchOffStartsTheResetDelay() async throws {
        let (service, tracker) = makeServiceWithTracker()
        service.invitationTrackerResetDelay = .milliseconds(1000)

        setInvitationAlerts(false, on: service)          // t = 0: first reset due at 1000
        try await Task.sleep(for: .milliseconds(500))
        setInvitationAlerts(true, on: service)
        setInvitationAlerts(false, on: service)          // t = 500: last reset due at 1500
        try await Task.sleep(for: .milliseconds(700))    // t = 1200: the first one is past due
        setInvitationAlerts(true, on: service)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(tracker.resetCount, 0)
    }

    private func makeServiceWithTracker() -> (CalendarService, InMemoryTracker) {
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let tracker = InMemoryTracker()
        let service = CalendarService(
            providers: [MutableProvider(account: account)],
            eventCacheStore: NullCache(),
            notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(),
            invitationTracker: tracker,
            invitationAlerts: RecordingPresenter(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        return (service, tracker)
    }

    private func setInvitationAlerts(_ enabled: Bool, on service: CalendarService) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        service.applySavedPreferences()
    }

    /// Polls instead of sleeping a fixed time: on a busy machine the reset can come late.
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func testTurningFeatureOffClosesThePanel() {
        UserDefaults.standard.set(false, forKey: enabledKey)
        let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)
        let presenter = RecordingPresenter()
        let service = makeService(provider: MutableProvider(account: account), presenter: presenter)

        service.applySavedPreferences()

        XCTAssertEqual(presenter.dismissCount, 1)
    }
}
