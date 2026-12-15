import XCTest
@testable import OWAWidget

final class CalendarEventCodableTests: XCTestCase {

    func testDecodeLegacyPayloadWithoutMetadataFields() throws {
        let accountID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let json = """
        {"id":"legacy","title":"T","startDate":1700000000,"endDate":1700003600,"location":null,"bodyPreview":null,"joinURL":null,"platform":"teams","isAllDay":false,"organizer":null,"attendees":[],"accountID":"33333333-3333-3333-3333-333333333333"}
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let event = try decoder.decode(CalendarEvent.self, from: json)

        XCTAssertFalse(event.isCancelled)
        XCTAssertFalse(event.isOrganizer)
        XCTAssertEqual(event.categories, [])
        XCTAssertEqual(event.id, "legacy")
        XCTAssertEqual(event.accountID, accountID)
    }

    func testEffectiveCancellationUsesRussianCancelledPrefix() {
        let event = CalendarEvent(
            id: "prefixed",
            title: "Отменено: ИИ агент по верхнеуровневой оценке",
            startDate: Date(timeIntervalSince1970: 1_700_000_000),
            endDate: Date(timeIntervalSince1970: 1_700_000_600),
            location: nil,
            bodyPreview: nil,
            joinURL: URL(string: "https://acme.ktalk.ru/room/1"),
            platform: .ktalk,
            isAllDay: false,
            organizer: nil,
            accountID: UUID(),
            isCancelled: false
        )

        XCTAssertTrue(event.isEffectivelyCancelled)
        XCTAssertNil(event.joinURLForActions)
    }

    func testEffectiveCancellationRespectsExplicitFlag() {
        let event = CalendarEvent(
            id: "flagged",
            title: "Обычная встреча",
            startDate: Date(timeIntervalSince1970: 1_700_000_000),
            endDate: Date(timeIntervalSince1970: 1_700_000_600),
            location: nil,
            bodyPreview: nil,
            joinURL: URL(string: "https://acme.ktalk.ru/room/2"),
            platform: .ktalk,
            isAllDay: false,
            organizer: nil,
            accountID: UUID(),
            isCancelled: true
        )

        XCTAssertTrue(event.isEffectivelyCancelled)
        XCTAssertNil(event.joinURLForActions)
    }

    /// Attachments survive the disk cache; an event saved before they were read decodes as
    /// "not known", so its details are loaded again.
    func testAttachmentsRoundTripAndLegacyPayload() throws {
        let file = MailAttachmentInfo(id: "A", name: "a.pdf", contentType: "application/pdf", size: 1, isInline: false, contentID: nil, isItemAttachment: false)
        let event = CalendarEvent(
            id: "e", title: "T", startDate: Date(timeIntervalSince1970: 0), endDate: Date(timeIntervalSince1970: 60), location: nil,
            bodyPreview: nil, joinURL: nil, platform: .generic, isAllDay: false, organizer: nil, accountID: UUID(),
            hasAttachments: true, detailedAttachments: [file]
        )
        let data = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(CalendarEvent.self, from: data)
        XCTAssertEqual(decoded.detailedAttachments, [file])
        XCTAssertTrue(decoded.hasAttachments)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["hasAttachments"] = nil
        object["detailedAttachments"] = nil
        let legacy = try JSONDecoder().decode(CalendarEvent.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.detailedAttachments)
        XCTAssertFalse(legacy.hasAttachments)
    }
}
