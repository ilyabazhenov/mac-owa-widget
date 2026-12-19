import XCTest
@testable import OWAWidget

/// "Delete from calendar" for cancelled meetings: silent, one sync at the end, a whole series
/// through its master when the master says it is cancelled, and a stop at a rejected password.
@MainActor
final class CancelledMeetingDeletionTests: XCTestCase {

    private actor RecordingProvider: CalendarProvider {
        nonisolated let account: CalendarAccount
        private(set) var removed: [String] = []
        private(set) var seriesDeleted: [String] = []
        var seriesIsCancelled = true
        var failure: Error?

        init(account: CalendarAccount) { self.account = account }

        func setSeriesCancelled(_ value: Bool) { seriesIsCancelled = value }
        func setFailure(_ error: Error?) { failure = error }

        func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] { [] }
        func validateCredentials() async throws {}
        func respondToMeeting(_ event: CalendarEvent, action: MeetingResponseAction) async throws {}

        func removeMeeting(_ event: CalendarEvent, mode: MeetingRemovalMode, message: String) async throws {
            if let failure { throw failure }
            XCTAssertEqual(mode, .deleteSilently)
            removed.append(event.id)
        }

        func deleteCancelledSeries(of occurrence: CalendarEvent) async throws -> Bool {
            if let failure { throw failure }
            guard seriesIsCancelled else { return false }
            seriesDeleted.append(occurrence.id)
            return true
        }
    }

    private final class NullEventCacheStore: EventCacheStoring {
        func load() -> EventCacheSnapshot? { nil }
        func save(events: [CalendarEvent], rangeStart: Date, rangeEnd: Date) {}
        func clear() {}
    }

    private let account = CalendarAccount(displayName: "Exchange", serverURL: "", email: "", accountType: .owa)

    private func event(
        _ id: String,
        title: String = "Planning",
        cancelled: Bool = true,
        organizer: Bool = false,
        series: String? = nil,
        changeKey: String? = "ck",
        day: Int = 0
    ) -> CalendarEvent {
        let start = Date().addingTimeInterval(3600 + Double(day) * 86_400)
        return CalendarEvent(
            id: id, title: title, startDate: start, endDate: start.addingTimeInterval(1800), location: nil, bodyPreview: nil,
            joinURL: nil, platform: .generic, isAllDay: false, organizer: "Organizer", accountID: account.id,
            isCancelled: cancelled, isOrganizer: organizer, responseType: organizer ? .organizer : .accepted,
            changeKey: changeKey, seriesID: series
        )
    }

    private func makeService(_ provider: RecordingProvider) -> CalendarService {
        CalendarService(
            providers: [provider],
            eventCacheStore: NullEventCacheStore(),
            notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
    }

    func testWhoCanDelete() {
        let service = makeService(RecordingProvider(account: account))
        XCTAssertTrue(service.canDeleteCancelled(event("a")))
        XCTAssertFalse(service.canDeleteCancelled(event("b", cancelled: false)))
        // An invitation titled "Cancelled: …" counts; the user's own meeting only by the flag.
        XCTAssertTrue(service.canDeleteCancelled(event("c", title: "Отменено: синк", cancelled: false)))
        XCTAssertFalse(service.canDeleteCancelled(event("d", title: "Отменено: синк", cancelled: false, organizer: true)))
        XCTAssertTrue(service.canDeleteCancelled(event("e", organizer: true)))
        XCTAssertFalse(service.canDeleteCancelled(event("f", changeKey: nil)))
    }

    func testDeletesOneMeetingAndTakesItOffTheCalendar() async {
        let provider = RecordingProvider(account: account)
        let service = makeService(provider)
        service.replaceEventsForTests([event("a"), event("b", cancelled: false)])

        let outcome = await service.deleteCancelled([event("a")])

        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.deleted, 1)
        let removed = await provider.removed
        XCTAssertEqual(removed, ["a"])
        XCTAssertEqual(service.events.map(\.id), ["b"])
    }

    func testWholeCancelledSeriesGoesThroughItsMaster() async {
        let provider = RecordingProvider(account: account)
        let service = makeService(provider)
        let occurrences = (0..<3).map { event("s\($0)", series: "S", day: $0 * 7) }
        service.replaceEventsForTests(occurrences)

        let outcome = await service.deleteCancelled([occurrences[1]])

        XCTAssertTrue(outcome.succeeded)
        let series = await provider.seriesDeleted
        let removed = await provider.removed
        XCTAssertEqual(series, ["s1"])
        XCTAssertEqual(removed, [])
        XCTAssertEqual(outcome.removedIDs, ["s0", "s1", "s2"])
        XCTAssertTrue(service.events.isEmpty)
    }

    /// One occurrence cancelled, the rest still on: only that one goes.
    func testPartlyCancelledSeriesDeletesOnlyTheOccurrence() async {
        let provider = RecordingProvider(account: account)
        let service = makeService(provider)
        service.replaceEventsForTests([event("s0", series: "S"), event("s1", cancelled: false, series: "S", day: 7)])

        _ = await service.deleteCancelled([event("s0", series: "S")])

        let series = await provider.seriesDeleted
        let removed = await provider.removed
        XCTAssertEqual(series, [])
        XCTAssertEqual(removed, ["s0"])
        XCTAssertEqual(service.events.map(\.id), ["s1"])
    }

    /// The loaded window does not prove the whole series is cancelled: the master decides.
    func testSeriesWhoseMasterIsNotCancelledDeletesLoadedOccurrences() async {
        let provider = RecordingProvider(account: account)
        await provider.setSeriesCancelled(false)
        let service = makeService(provider)
        let occurrences = (0..<2).map { event("s\($0)", series: "S", day: $0 * 7) }
        service.replaceEventsForTests(occurrences)

        let outcome = await service.deleteCancelled(occurrences)

        XCTAssertTrue(outcome.succeeded)
        let removed = await provider.removed
        XCTAssertEqual(removed, ["s0", "s1"])
    }

    func testStopsAtRejectedPassword() async {
        let provider = RecordingProvider(account: account)
        await provider.setFailure(OWAError.httpError(401, "Unauthorized"))
        let service = makeService(provider)
        let targets = [event("a"), event("b", day: 1), event("c", day: 2)]
        service.replaceEventsForTests(targets)

        let outcome = await service.deleteCancelled(targets)

        XCTAssertEqual(outcome.deleted, 0)
        XCTAssertEqual(outcome.failure?.stopsRetries, true)
        XCTAssertEqual(service.events.count, 3)
    }

    func testBulkListFoldsAWholeSeries() {
        let service = makeService(RecordingProvider(account: account))
        let localization = LocalizationService(selectedLanguage: .russian, preferredLanguages: ["ru-RU"])
        service.replaceEventsForTests([event("a", title: "Демо")] + (0..<3).map { event("s\($0)", title: "Синк", series: "S", day: $0 * 7) })
        let lines = CancelledBulkDeletion.lines(service.deletableCancelledEvents, service: service, localization: localization)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.contains { $0.hasPrefix("Синк, вся серия — ") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("Демо — ") })
    }

    func testSeriesMasterPayloads() throws {
        let get = OWACancelledSeriesPayload.getMasterJSON(occurrenceID: "occ&1", timeZoneID: "UTC")
        let body = try XCTUnwrap(get["Body"] as? [String: Any])
        let ids = try XCTUnwrap(body["ItemIds"] as? [[String: Any]])
        XCTAssertEqual(ids.first?["__type"] as? String, "RecurringMasterItemId:#Exchange")
        XCTAssertEqual(ids.first?["OccurrenceId"] as? String, "occ&1")
        let delete = OWACancelledSeriesPayload.deleteMasterJSON(occurrenceID: "occ", timeZoneID: "UTC")
        let deleteBody = try XCTUnwrap(delete["Body"] as? [String: Any])
        XCTAssertEqual(deleteBody["SendMeetingCancellations"] as? String, "SendToNone")
        XCTAssertEqual(deleteBody["DeleteType"] as? String, "MoveToDeletedItems")
        XCTAssertTrue(OWACancelledSeriesPayload.getMasterSOAP(occurrenceID: "a&b").contains(#"OccurrenceId="a&amp;b""#))
        XCTAssertTrue(OWACancelledSeriesPayload.deleteMasterSOAP(occurrenceID: "x").contains("SendToNone"))

        let answer: [String: Any] = ["Body": ["ResponseMessages": ["Items": [["Items": [["IsCancelled": true]]]]]]]
        XCTAssertEqual(OWACancelledSeriesPayload.isCancelled(json: answer), true)
        XCTAssertNil(OWACancelledSeriesPayload.isCancelled(json: ["Body": [:]] as [String: Any]))
        XCTAssertEqual(OWACancelledSeriesPayload.isCancelled(soap: "<t:CalendarItem><t:IsCancelled>false</t:IsCancelled>"), false)
        XCTAssertEqual(OWACancelledSeriesPayload.isCancelled(soap: "<t:IsCancelled>true</t:IsCancelled>"), true)
    }
}
