import XCTest
@testable import OWAWidget

@MainActor
final class CalendarServiceOfflineTests: XCTestCase {
    override func tearDown() {
        super.tearDown()
        UserDefaults.standard.removeObject(forKey: "meetingReminderStyle")
        UserDefaults.standard.removeObject(forKey: "menuBarDisplayMode")
        UserDefaults.standard.removeObject(forKey: "OWA_AUTH_PROBE_INTERVAL_SECONDS")
    }

    func testAccountRemovalDropsOnlyItsEventsThenClearsLastCoverage() {
        let first = CalendarAccount(displayName: "A", serverURL: "", email: "")
        let second = CalendarAccount(displayName: "B", serverURL: "", email: "")
        let cache = InMemoryEventCacheStore(snapshot: nil)
        cache.save(events: [makeEvent(id: "A", accountID: first.id), makeEvent(id: "B", accountID: second.id)],
                   rangeStart: Date(), rangeEnd: Date() + 86400)
        let service = CalendarService(providers: [], eventCacheStore: cache,
                                      notificationService: SilentNotificationService(),
                                      customMeetingReminders: SilentMeetingReminderController(),
                                      loadPersistedAccounts: false, startBackgroundTasks: false)
        service.replaceAccountsForTests([second])
        service.requestEventFocus("A")
        let savedAt = cache.snapshot?.savedAt
        service.discardCalendarData(for: first.id)
        XCTAssertEqual(service.events.map(\.id), ["B"])
        XCTAssertEqual(cache.snapshot?.events.map(\.id), ["B"])
        XCTAssertEqual(cache.snapshot?.savedAt, savedAt)
        XCTAssertNil(service.eventFocusRequest)
        service.replaceAccountsForTests([])
        service.discardCalendarData(for: second.id)
        XCTAssertTrue(service.events.isEmpty)
        XCTAssertNil(cache.snapshot)
        XCTAssertNil(service.eventCoverage)
    }

    func testInitRestoresEventsFromCache() {
        let cachedEvent = makeEvent(id: "cached-init")
        let cache = InMemoryEventCacheStore(
            snapshot: EventCacheSnapshot(
                version: 1,
                savedAt: Date(timeIntervalSince1970: 100),
                rangeStart: Date(timeIntervalSince1970: 50),
                rangeEnd: Date(timeIntervalSince1970: 150),
                events: [cachedEvent]
            )
        )

        let service = CalendarService(
            providers: [],
            eventCacheStore: cache,
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        XCTAssertEqual(service.events, [cachedEvent])
        XCTAssertNotNil(service.eventCoverage)
        XCTAssertFalse(service.calendarIsComplete, "A cached range may come from a partial sync")
    }

    func testFailedSyncFallsBackToCachedEventsWhenMemoryIsEmpty() async {
        let cachedEvent = makeEvent(id: "cached-fallback")
        let cache = InMemoryEventCacheStore(
            snapshot: EventCacheSnapshot(
                version: 1,
                savedAt: Date(timeIntervalSince1970: 100),
                rangeStart: Date(timeIntervalSince1970: 50),
                rangeEnd: Date(timeIntervalSince1970: 150),
                events: [cachedEvent]
            )
        )

        let service = CalendarService(
            providers: [FailingProvider()],
            eventCacheStore: cache,
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceEventsForTests([])

        await service.performSyncForTests()

        XCTAssertEqual(service.events, [cachedEvent])
        guard case .offlineCached = service.syncStatus else {
            return XCTFail("Expected offlineCached status")
        }
    }

    func testSuccessfulSyncPersistsEventsToCache() async {
        let fetchedEvent = makeEvent(id: "fetched-event")
        let cache = InMemoryEventCacheStore(snapshot: nil)
        let service = CalendarService(
            providers: [SuccessfulProvider(events: [fetchedEvent])],
            eventCacheStore: cache,
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        await service.performSyncForTests()

        XCTAssertEqual(service.events, [fetchedEvent])
        XCTAssertEqual(cache.snapshot?.events, [fetchedEvent])
    }

    func testFailedSyncWithoutCacheSetsErrorStatus() async {
        let cache = InMemoryEventCacheStore(snapshot: nil)
        let service = CalendarService(
            providers: [FailingProvider()],
            eventCacheStore: cache,
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceEventsForTests([])

        await service.performSyncForTests()

        XCTAssertTrue(service.events.isEmpty)
        guard case .error = service.syncStatus else {
            return XCTFail("Expected error status when cache is absent")
        }
    }

    func testLegacyReminderStyleMigratesSilentlyToInApp() {
        UserDefaults.standard.set("both", forKey: "meetingReminderStyle")
        let service = CalendarService(
            providers: [],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        XCTAssertEqual(service.meetingReminderStyle, .inApp)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "meetingReminderStyle"), MeetingReminderStyle.inApp.rawValue)
    }

    func testSyncWithoutProvidersClosesActiveReminder() async {
        let reminderController = RecordingMeetingReminderController()
        let service = CalendarService(
            providers: [],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: reminderController,
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        await service.performSyncForTests()

        XCTAssertEqual(reminderController.cancelCalls, [true])
    }

    func testFailedSyncReschedulesRemindersFromMemoryEvents() async {
        let memoryEvent = makeEvent(id: "memory-event")
        let reminderController = RecordingMeetingReminderController()
        let service = CalendarService(
            providers: [FailingProvider()],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: reminderController,
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceEventsForTests([memoryEvent])

        await service.performSyncForTests()

        XCTAssertEqual(reminderController.rescheduledEvents, [[memoryEvent]])
    }

    func testFailedSyncReschedulesRemindersFromDiskCacheWhenMemoryEmpty() async {
        let cachedEvent = makeEvent(id: "disk-cached-event")
        let cache = InMemoryEventCacheStore(
            snapshot: EventCacheSnapshot(
                version: 1,
                savedAt: Date(timeIntervalSince1970: 100),
                rangeStart: Date(timeIntervalSince1970: 50),
                rangeEnd: Date(timeIntervalSince1970: 150),
                events: [cachedEvent]
            )
        )
        let reminderController = RecordingMeetingReminderController()
        let service = CalendarService(
            providers: [FailingProvider()],
            eventCacheStore: cache,
            notificationService: NoOpNotificationService(),
            customMeetingReminders: reminderController,
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceEventsForTests([])

        await service.performSyncForTests()

        XCTAssertEqual(reminderController.rescheduledEvents, [[cachedEvent]])
    }

    func testSingleAuthFailureDoesNotLatch() async {
        // A one-off *ambiguous* auth blip (a 401/440 on a data request — transient session
        // expiry, a load-balancer hiccup) must not flip the "wrong password" state — for these
        // the breaker only latches after `authFailureThreshold` consecutive failures. (A confirmed
        // logon-page rejection latches immediately; see testDefinitiveAuthRejectionLatchesImmediately.)
        let service = CalendarService(
            providers: [AuthFailingProvider()],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        await service.performSyncForTests()
        XCTAssertFalse(service.syncStatus.isAuthenticationRequired, "A single ambiguous 401 must not latch")
    }

    func testDefinitiveAuthRejectionLatchesImmediately() async {
        // A confirmed credential rejection (`authenticationFailed` — the login flow reached the
        // OWA logon page and it declined) is not a transient blip, so it must latch the
        // wrong-password state on the FIRST failure without riding out the threshold.
        let provider = DefinitiveAuthRejectionProvider()
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        await service.performSyncForTests()
        XCTAssertTrue(
            service.syncStatus.isAuthenticationRequired,
            "A confirmed logon-page rejection must latch on the first failure"
        )
        let calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 1, "Latched on the first failure — no second attempt needed")
    }

    func testAuthFailureLatchesAfterThresholdConsecutiveFailures() async {
        let provider = AuthFailingProvider()
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        // Drive to the consecutive-failure threshold (default 2): first failure is transient,
        // the second latches.
        await service.performSyncForTests()
        XCTAssertFalse(service.syncStatus.isAuthenticationRequired)
        await service.performSyncForTests()
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired, "Latches after threshold failures")
        let callsAtLatch = await provider.fetchCallCount
        XCTAssertEqual(callsAtLatch, 2)

        // Once latched, scheduler-driven syncs are skipped until the probe interval elapses,
        // so the provider must not be hit again (no lockout-inducing hammering).
        await service.performSyncForTests()
        await service.performSyncForTests()
        let callsAfterLatch = await provider.fetchCallCount
        XCTAssertEqual(callsAfterLatch, 2, "Latched breaker must skip syncs within the probe interval")
    }

    func testRetryAfterAuthBlockResumesSyncWithFixedCredentials() async {
        let event = makeEvent(id: "after-fix")
        let provider = RecoverableAuthProvider(failuresBeforeSuccess: 2, events: [event])
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        // Latch the breaker on the wrong-credentials phase (threshold = 2).
        await service.performSyncForTests()
        await service.performSyncForTests()
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired)

        // The user taps "retry" (credentials now accepted) — sync resumes without re-entry.
        await service.retryAfterAuthBlockForTests()
        XCTAssertEqual(service.events, [event])
        guard case .lastSynced = service.syncStatus else {
            return XCTFail("Expected lastSynced after a successful retry")
        }
    }

    func testAuthBlockProbeIsThrottledThenFiresAfterInterval() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_000))
        let provider = AuthFailingProvider()
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false,
            clock: clock.now
        )

        // Latch the breaker (threshold = 2).
        await service.performSyncForTests()
        await service.performSyncForTests()
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired)
        var calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 2)

        // Within the 30-min probe interval: every scheduler tick is skipped (no hammering).
        clock.advance(by: 29 * 60)
        await service.performSyncForTests()
        calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 2, "No probe before the interval elapses")

        // Past the interval: exactly one probe fires; its auth failure re-latches the block.
        clock.advance(by: 2 * 60)
        await service.performSyncForTests()
        calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 3, "One probe fires after the interval")
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired, "A failed probe stays latched")
    }

    func testAuthBlockProbeSuccessClearsLatch() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_000))
        let event = makeEvent(id: "probe-ok")
        let provider = RecoverableAuthProvider(failuresBeforeSuccess: 2, events: [event])
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false,
            clock: clock.now
        )

        await service.performSyncForTests()
        await service.performSyncForTests()
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired)

        // After the interval, the auto-probe succeeds (credentials now accepted) and the
        // block clears on its own — no user action.
        clock.advance(by: 31 * 60)
        await service.performSyncForTests()
        XCTAssertEqual(service.events, [event])
        guard case .lastSynced = service.syncStatus else {
            return XCTFail("Expected a successful auto-probe to clear the latch")
        }
    }

    func testAuthBlockProbeFailingWithNonAuthErrorStaysLatched() async {
        // Regression for #4: a probe that hits a network/server error (not a 401) hasn't
        // proven the block cleared, so it must stay latched rather than drop to a
        // non-blocking status that lets the scheduler hammer the rejected credentials.
        let clock = MutableClock(Date(timeIntervalSince1970: 1_000))
        let provider = AuthThenNetworkFailProvider(authFailures: 2)
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false,
            clock: clock.now
        )

        await service.performSyncForTests()
        await service.performSyncForTests()
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired)
        var calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 2)

        clock.advance(by: 31 * 60)
        await service.performSyncForTests()  // probe → non-auth error
        calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 3, "Probe was attempted")
        XCTAssertTrue(service.syncStatus.isAuthenticationRequired, "Non-auth probe failure stays latched")

        // The re-latch reschedules the probe, so the next tick is throttled again.
        await service.performSyncForTests()
        calls = await provider.fetchCallCount
        XCTAssertEqual(calls, 3, "Re-latched block is throttled again")
    }

    func testFailedSyncReschedulesRemindersEvenWithNoEvents() async {
        let reminderController = RecordingMeetingReminderController()
        let service = CalendarService(
            providers: [FailingProvider()],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: reminderController,
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceEventsForTests([])

        await service.performSyncForTests()

        XCTAssertEqual(reminderController.rescheduledEvents, [[]])
    }

    func testMenuBarDisplayModeDefaultsToCountdown() {
        UserDefaults.standard.removeObject(forKey: "menuBarDisplayMode")
        let service = CalendarService(
            providers: [],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        XCTAssertEqual(service.menuBarDisplayMode, .countdown)
    }

    func testMenuBarDisplayModePersistsAndRestoresFromUserDefaults() {
        UserDefaults.standard.removeObject(forKey: "menuBarDisplayMode")
        let firstService = CalendarService(
            providers: [],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        firstService.menuBarDisplayMode = .status

        let secondService = CalendarService(
            providers: [],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )

        XCTAssertEqual(secondService.menuBarDisplayMode, .status)
    }

    func testLoadDetailsFetchesOnceThenServesFromCache() async throws {
        let attendees = [EventAttendee(name: "X", email: "x@y.z", kind: .required, response: .accepted)]
        let provider = CountingDetailsProvider(result: CalendarEventDetails(attendees: attendees, body: "Full agenda"))
        let event = makeEvent(id: "evt", accountID: provider.account.id)
        let service = makeAttendeesService(provider: provider, events: [event])

        let first = try await service.loadDetails(for: event)
        XCTAssertEqual(first.attendees, attendees)
        var calls = await provider.callCount
        XCTAssertEqual(calls, 1)
        // Attendees and the full body are both cached back onto the event in the store.
        XCTAssertEqual(service.events.first { $0.id == "evt" }?.detailedAttendees, attendees)
        XCTAssertEqual(service.events.first { $0.id == "evt" }?.fullBody, "Full agenda")

        // Re-opening passes the now-cached event; loadDetails must short-circuit (no 2nd request).
        let cached = try XCTUnwrap(service.events.first { $0.id == "evt" })
        let second = try await service.loadDetails(for: cached)
        XCTAssertEqual(second.attendees, attendees)
        XCTAssertEqual(second.body, "Full agenda")
        calls = await provider.callCount
        XCTAssertEqual(calls, 1)
    }

    func testLoadDetailsCachesEmptyResultToAvoidRefetch() async throws {
        let provider = CountingDetailsProvider(result: CalendarEventDetails(attendees: [], body: nil))
        let event = makeEvent(id: "evt-empty", accountID: provider.account.id)
        let service = makeAttendeesService(provider: provider, events: [event])

        _ = try await service.loadDetails(for: event)
        // Empty list is cached as [] (not nil) so re-open does not hit the network again.
        XCTAssertEqual(service.events.first { $0.id == "evt-empty" }?.detailedAttendees, [])
        let cached = try XCTUnwrap(service.events.first { $0.id == "evt-empty" })
        _ = try await service.loadDetails(for: cached)
        let calls = await provider.callCount
        XCTAssertEqual(calls, 1)
    }

    /// A meeting's card and the agenda offer "Try again": with a rejected password each try would
    /// be one more attempt towards an AD lockout.
    func testRejectedPasswordStopsFurtherDetailRequests() async throws {
        let provider = CountingDetailsProvider(failure: OWAError.authenticationFailed("rejected"))
        let service = makeAttendeesService(provider: provider, events: [])
        for _ in 0..<3 {
            do {
                _ = try await service.loadDetails(for: makeEvent(id: "evt", accountID: provider.account.id))
                XCTFail("expected a failure")
            } catch {}
        }
        XCTAssertTrue(service.syncStatus.blocksSync)
        let calls = await provider.callCount
        XCTAssertEqual(calls, 1)
    }

    /// The calendars of this Mac have no password to reject.
    func testLocalCalendarDetailsLoadWhileExchangeIsBlocked() async throws {
        let provider = CountingDetailsProvider(
            result: CalendarEventDetails(attendees: [], body: "Agenda"),
            account: CalendarAccount(displayName: "iCloud", serverURL: "", email: "", accountType: .eventKit)
        )
        let service = makeAttendeesService(provider: provider, events: [])
        service.reportExternalRequestFailure(OWAError.authenticationFailed("rejected"), context: "test")
        XCTAssertTrue(service.syncStatus.blocksSync)
        let details = try await service.loadDetails(for: makeEvent(id: "evt", accountID: provider.account.id))
        XCTAssertEqual(details.body, "Agenda")
    }

    private func makeAttendeesService(
        provider: any CalendarProvider,
        events: [CalendarEvent]
    ) -> CalendarService {
        let service = CalendarService(
            providers: [provider],
            eventCacheStore: InMemoryEventCacheStore(snapshot: nil),
            notificationService: NoOpNotificationService(),
            customMeetingReminders: NoOpMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceEventsForTests(events)
        return service
    }

    private func makeEvent(id: String) -> CalendarEvent {
        makeEvent(id: id, accountID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
    }

    private func makeEvent(id: String, accountID: UUID) -> CalendarEvent {
        CalendarEvent(
            id: id,
            title: "Test Event",
            startDate: Date(timeIntervalSince1970: 200),
            endDate: Date(timeIntervalSince1970: 260),
            location: nil,
            bodyPreview: nil,
            joinURL: nil,
            platform: .generic,
            isAllDay: false,
            organizer: nil,
            attendees: [],
            accountID: accountID
        )
    }
}

private actor CountingDetailsProvider: CalendarProvider {
    let account: CalendarAccount
    private let result: CalendarEventDetails
    private let failure: Error?
    private(set) var callCount = 0

    init(
        result: CalendarEventDetails = CalendarEventDetails(attendees: [], body: nil), failure: Error? = nil,
        account: CalendarAccount = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")
    ) {
        self.result = result
        self.failure = failure
        self.account = account
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] { [] }
    func validateCredentials() async throws {}

    func fetchDetails(for event: CalendarEvent) async throws -> CalendarEventDetails {
        callCount += 1
        if let failure { throw failure }
        return result
    }
}

private actor SuccessfulProvider: CalendarProvider {
    let account = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")
    private let events: [CalendarEvent]

    init(events: [CalendarEvent]) {
        self.events = events
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        events
    }

    func validateCredentials() async throws {}
}

private actor FailingProvider: CalendarProvider {
    let account = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        throw URLError(.notConnectedToInternet)
    }

    func validateCredentials() async throws {}
}

/// Throws an *ambiguous* 401 — the case the breaker rides out across `authFailureThreshold`
/// failures (a transient session/load-balancer blip), as opposed to a confirmed logon-page
/// rejection (`authenticationFailed`) which latches immediately.
private actor AuthFailingProvider: CalendarProvider {
    let account = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")
    private(set) var fetchCallCount = 0

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        fetchCallCount += 1
        throw OWAError.httpError(401, "unauthorized")
    }

    func validateCredentials() async throws {}
}

/// Throws a confirmed credential rejection (`authenticationFailed`) — the definitive case that
/// must latch the wrong-password state on the very first failure, without the threshold grace.
private actor DefinitiveAuthRejectionProvider: CalendarProvider {
    let account = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")
    private(set) var fetchCallCount = 0

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        fetchCallCount += 1
        throw OWAError.authenticationFailed("wrong password")
    }

    func validateCredentials() async throws {}
}

/// Hand-advanceable clock for deterministic auth-probe timing tests.
private final class MutableClock {
    private var current: Date
    init(_ start: Date) { current = start }
    func advance(by interval: TimeInterval) { current = current.addingTimeInterval(interval) }
    func now() -> Date { current }
}

/// Throws auth errors a fixed number of times to latch the breaker, then throws a non-auth
/// (network) error — models a probe that can't confirm whether the block has cleared.
private actor AuthThenNetworkFailProvider: CalendarProvider {
    let account = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")
    private var authFailuresRemaining: Int
    private(set) var fetchCallCount = 0

    init(authFailures: Int) {
        self.authFailuresRemaining = authFailures
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        fetchCallCount += 1
        if authFailuresRemaining > 0 {
            authFailuresRemaining -= 1
            throw OWAError.httpError(401, "unauthorized")
        }
        throw URLError(.timedOut)
    }

    func validateCredentials() async throws {}
}

/// Fails with an auth error a fixed number of times, then succeeds — models a transient
/// rejection (expired session / cleared AD lockout) that resolves after the user retries.
private actor RecoverableAuthProvider: CalendarProvider {
    let account = CalendarAccount(displayName: "Test", serverURL: "example.com", email: "a@b.c")
    private var failuresRemaining: Int
    private let events: [CalendarEvent]
    private(set) var fetchCallCount = 0

    init(failuresBeforeSuccess: Int, events: [CalendarEvent]) {
        self.failuresRemaining = failuresBeforeSuccess
        self.events = events
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        fetchCallCount += 1
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw OWAError.httpError(401, "unauthorized")
        }
        return events
    }

    func validateCredentials() async throws {}
}

private final class InMemoryEventCacheStore: EventCacheStoring {
    var snapshot: EventCacheSnapshot?

    init(snapshot: EventCacheSnapshot?) {
        self.snapshot = snapshot
    }

    func load() -> EventCacheSnapshot? {
        snapshot
    }

    func save(_ snapshot: EventCacheSnapshot) {
        self.snapshot = snapshot
    }

    func clear() {
        snapshot = nil
    }
}

private actor NoOpNotificationService: NotificationServicing {
    func setup(localization: NotificationLocalization) {}
    func requestAuthorization() async {}
    func removeAllPendingMeetingNotifications() async {}
    func scheduleNotifications(for events: [CalendarEvent], leadMinutes: Int, localization: NotificationLocalization) async {}
}

@MainActor
private final class NoOpMeetingReminderController: CustomMeetingReminderControlling {
    func discardReminders(for accountID: UUID) {}
    func cancelAll(closeActiveReminder: Bool) {}
    func reschedule(
        events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization,
        sound: MeetingReminderSound
    ) {}
}

@MainActor
private final class RecordingMeetingReminderController: CustomMeetingReminderControlling {
    private(set) var cancelCalls: [Bool] = []
    private(set) var rescheduledEvents: [[CalendarEvent]] = []

    func discardReminders(for accountID: UUID) {}
    func cancelAll(closeActiveReminder: Bool) {
        cancelCalls.append(closeActiveReminder)
    }

    func reschedule(
        events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization,
        sound: MeetingReminderSound
    ) {
        rescheduledEvents.append(events)
    }
}
