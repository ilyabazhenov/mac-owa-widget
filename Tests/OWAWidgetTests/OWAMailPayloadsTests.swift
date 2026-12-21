import XCTest
@testable import OWAWidget

final class OWAMailPayloadsTests: XCTestCase {
    private let zone = "Russian Standard Time"

    private func roundTrip(_ payload: [String: Any]) throws -> [String: Any] {
        let text = OWAClient.serializeJSONTypeFirst(payload)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func body(_ payload: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap(try roundTrip(payload)["Body"] as? [String: Any])
    }

    func testTypeComesFirstInSerializedJSON() {
        let text = OWAClient.serializeJSONTypeFirst(OWAMailPayloads.getItem(MailItemRef(id: "I1", changeKey: "CK"), timeZoneID: zone))
        XCTAssertTrue(text.hasPrefix("{\"__type\":\"GetItemJsonRequest:#Exchange\""))
        XCTAssertTrue(text.contains("{\"__type\":\"ItemId:#Exchange\",\"ChangeKey\":\"CK\",\"Id\":\"I1\"}"))
    }

    func testFindConversationFirstPageAndSeek() throws {
        let first = try body(OWAMailPayloads.findConversation(
            folder: OWAMailPayloads.distinguishedFolderID(.inbox), cursor: .first, filter: .all, sentItems: false, timeZoneID: zone
        ))
        let paging = try XCTUnwrap(first["Paging"] as? [String: Any])
        XCTAssertEqual(paging["__type"] as? String, "IndexedPageView:#Exchange")
        XCTAssertEqual(paging["MaxEntriesReturned"] as? Int, 25)
        XCTAssertEqual(first["ShapeName"] as? String, "ConversationListView")
        XCTAssertEqual(first["ViewFilter"] as? String, "All")

        let next = try body(OWAMailPayloads.findConversation(
            folder: OWAMailPayloads.folderID("F1"), cursor: .after(instanceKey: "KEY"), filter: .unread, sentItems: true, timeZoneID: zone
        ))
        let seek = try XCTUnwrap(next["Paging"] as? [String: Any])
        XCTAssertEqual(seek["__type"] as? String, "SeekToConditionPageView:#Exchange")
        let condition = try XCTUnwrap((seek["Condition"] as? [String: Any])?["Item"] as? [String: Any])
        XCTAssertEqual((condition["Item"] as? [String: Any])?["FieldURI"] as? String, "ConversationInstanceKey")
        XCTAssertEqual(((condition["FieldURIOrConstant"] as? [String: Any])?["Item"] as? [String: Any])?["Value"] as? String, "KEY")
        XCTAssertEqual(next["ShapeName"] as? String, "ConversationSentItemsListView")
        XCTAssertEqual(next["ViewFilter"] as? String, "Unread")
    }

    func testReadingShapeHasNoScriptHooks() throws {
        let request = try body(OWAMailPayloads.getConversationItems(conversationID: "C1", foldersToIgnore: ["DEL"], timeZoneID: zone))
        let shape = try XCTUnwrap(request["ItemShape"] as? [String: Any])
        XCTAssertNil(shape["InlineImageUrlOnLoadTemplate"])
        XCTAssertNil(shape["InlineImageCustomDataTemplate"])
        XCTAssertEqual(shape["FilterHtmlContent"] as? Bool, true)
        XCTAssertEqual(shape["BlockExternalImagesIfSenderUntrusted"] as? Bool, true)
        XCTAssertEqual((request["FoldersToIgnore"] as? [[String: Any]])?.first?["Id"] as? String, "DEL")
    }

    func testConversationItemsForSeveralConversations() throws {
        let request = try body(OWAMailPayloads.getConversationItems(conversationIDs: ["C1", "C2"], foldersToIgnore: ["DEL"], maximumBodySize: 1_024, timeZoneID: zone))
        let conversations = try XCTUnwrap(request["Conversations"] as? [[String: Any]])
        XCTAssertEqual(conversations.compactMap { ($0["ConversationId"] as? [String: Any])?["Id"] as? String }, ["C1", "C2"])
        XCTAssertEqual((request["ItemShape"] as? [String: Any])?["MaximumBodySize"] as? Int, 1_024)
        XCTAssertEqual((request["ItemShape"] as? [String: Any])?["FilterHtmlContent"] as? Bool, true, "the same reading shape")
        XCTAssertEqual((request["FoldersToIgnore"] as? [[String: Any]])?.first?["Id"] as? String, "DEL")
    }

    func testUpdateItemNeverSendsReadReceipts() throws {
        for update in [MailItemUpdate.isRead(true), .isRead(false), .categories(["X"]), .flag(.flagged)] {
            let request = try body(OWAMailPayloads.updateItem(MailItemTarget(MailItemRef(id: "I1", changeKey: "CK"), kind: .note), update: update, timeZoneID: zone))
            XCTAssertEqual(request["SuppressReadReceipts"] as? Bool, true)
            XCTAssertEqual(request["MessageDisposition"] as? String, "SaveOnly")
        }
        let read = try body(OWAMailPayloads.updateItem(MailItemTarget(MailItemRef(id: "I1", changeKey: "CK"), kind: .note), update: .isRead(false), timeZoneID: zone))
        let change = try XCTUnwrap((read["ItemChanges"] as? [[String: Any]])?.first)
        let set = try XCTUnwrap((change["Updates"] as? [[String: Any]])?.first)
        XCTAssertEqual((set["Path"] as? [String: Any])?["FieldURI"] as? String, "IsRead")
        XCTAssertEqual((set["Item"] as? [String: Any])?["IsRead"] as? Bool, false)
        XCTAssertEqual((set["Item"] as? [String: Any])?["__type"] as? String, "Message:#Exchange")
    }

    /// A flag on a meeting response sent as a plain `Message` fails with `ErrorItemNotFound` ("ID
    /// type 9; actual type 12"), and OWA does not deserialize `MeetingResponseMessage` there:
    /// meeting messages go as the base `Item`, each change on its own inside one batch.
    func testUpdateItemNamesEachItemsOwnType() throws {
        let targets = [
            MailItemTarget(MailItemRef(id: "R", changeKey: nil), kind: .meetingResponse),
            MailItemTarget(MailItemRef(id: "Q", changeKey: nil), kind: .meetingRequest),
            MailItemTarget(MailItemRef(id: "X", changeKey: nil), kind: .meetingCancellation),
            MailItemTarget(MailItemRef(id: "N", changeKey: nil), kind: .note),
        ]
        let request = try body(OWAMailPayloads.updateItems(targets, update: .flag(.flagged), timeZoneID: zone))
        let types = try XCTUnwrap(request["ItemChanges"] as? [[String: Any]]).map { change in
            (((change["Updates"] as? [[String: Any]])?.first?["Item"]) as? [String: Any])?["__type"] as? String
        }
        XCTAssertEqual(types, ["Item:#Exchange", "Item:#Exchange", "Item:#Exchange", "Message:#Exchange"])
        let item = try XCTUnwrap((((request["ItemChanges"] as? [[String: Any]])?.first?["Updates"] as? [[String: Any]])?.first?["Item"]) as? [String: Any])
        XCTAssertEqual((item["Flag"] as? [String: Any])?["FlagStatus"] as? String, "Flagged")
    }

    /// `IsRead` as `Message` is what marked invitations read before; any other name there broke it.
    func testReadStateIsAlwaysAMessage() throws {
        for kind in [MailItemKind.meetingRequest, .meetingResponse, .meetingCancellation, .note] {
            let request = try body(OWAMailPayloads.updateItem(MailItemTarget(MailItemRef(id: "I", changeKey: nil), kind: kind), update: .isRead(true), timeZoneID: zone))
            let item = (((request["ItemChanges"] as? [[String: Any]])?.first?["Updates"] as? [[String: Any]])?.first?["Item"]) as? [String: Any]
            XCTAssertEqual(item?["__type"] as? String, "Message:#Exchange", "\(kind)")
        }
    }

    func testDateRestrictionUpperBoundIsTheNextDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let from = calendar.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 15))!
        let to = calendar.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 9))!
        let restriction = try XCTUnwrap(OWAMailPayloads.dateRestriction(from: from, to: to, calendar: calendar))
        let text = OWAClient.serializeJSONTypeFirst(restriction)
        XCTAssertTrue(text.contains("\"IsLessThanOrEqualTo:#Exchange\""))
        XCTAssertTrue(text.contains("\"Value\":\"2026-10-18\""))
        XCTAssertTrue(text.contains("\"Value\":\"2026-10-12\""))
        XCTAssertNil(OWAMailPayloads.dateRestriction(from: nil, to: nil, calendar: calendar))
    }

    func testSearchRefinersAndOffsets() throws {
        var query = MailSearchQuery(text: " release ", scope: .distinguished(.inbox))
        query.from = ["g.miller@example.com"]
        query.hasAttachments = true
        XCTAssertEqual(OWAMailPayloads.refinerQueries(for: query), [
            "ShallowRefiner::SearchScope:from:\"g.miller@example.com\"",
            "ShallowRefiner::SearchScope:hasattachment:true",
        ])
        let first = try body(OWAMailPayloads.executeSearch(sessionID: "S", query: query, offset: 0, count: 25, calendar: .current, timeZoneID: zone))
        XCTAssertEqual(first["Query"] as? String, "release")
        XCTAssertEqual(first["RetrieveRefiners"] as? Bool, true)
        XCTAssertEqual(first["MaxResultsCountHint"] as? Int, 250)
        let scope = try XCTUnwrap((first["SearchScope"] as? [[String: Any]])?.first?["FolderScope"] as? [String: Any])
        XCTAssertEqual((scope["BaseFolderId"] as? [String: Any])?["Id"] as? String, "inbox")
        let next = try body(OWAMailPayloads.executeSearch(sessionID: "S", query: MailSearchQuery(text: "x"), offset: 25, count: 50, calendar: .current, timeZoneID: zone))
        XCTAssertEqual(next["RetrieveRefiners"] as? Bool, false)
        XCTAssertTrue(next["SearchRefiners"] is NSNull)
        XCTAssertTrue(next["SearchRestrictions"] is NSNull)
        XCTAssertEqual(next["ItemTypes"] as? String, "MailConversations")
        var messages = MailSearchQuery(text: "x")
        messages.asMessages = true
        let asMessages = try body(OWAMailPayloads.executeSearch(sessionID: "S", query: messages, offset: 0, count: 25, calendar: .current, timeZoneID: zone))
        XCTAssertEqual(asMessages["ItemTypes"] as? String, "MailItems", "grouping off: the search answers with messages")
    }

    /// Exchange finds nothing for an empty `Query`, whatever the refiners say: a search by filters
    /// alone writes them into the query as KQL (checked live), and the refiners still go.
    func testFilterOnlySearchPutsFiltersIntoTheQuery() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Moscow"))
        let october = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 15)))

        var sender = MailSearchQuery(text: "  ")
        sender.from = ["Digest@example.com"]
        sender.receivedFrom = october
        XCTAssertEqual(OWAMailPayloads.queryText(for: sender, calendar: calendar), "from:\"Digest@example.com\"")
        let request = try body(OWAMailPayloads.executeSearch(sessionID: "S", query: sender, offset: 0, count: 25, calendar: calendar, timeZoneID: zone))
        XCTAssertEqual(request["Query"] as? String, "from:\"Digest@example.com\"")
        XCTAssertEqual((request["SearchRefiners"] as? [[String: Any]])?.count, 1, "the refiner still narrows")
        XCTAssertFalse(request["SearchRestrictions"] is NSNull, "the date restriction stays")

        var two = MailSearchQuery(text: "")
        two.from = ["a@example.com", "b\"@example.com"]
        two.hasAttachments = false
        XCTAssertEqual(OWAMailPayloads.queryText(for: two, calendar: calendar), "(from:\"a@example.com\" OR from:\"b@example.com\") hasattachment:false")

        var since = MailSearchQuery(text: "")
        since.receivedFrom = october
        XCTAssertEqual(OWAMailPayloads.queryText(for: since, calendar: calendar), "received>=2026-10-01")
        var until = MailSearchQuery(text: "")
        until.receivedTo = october
        XCTAssertEqual(OWAMailPayloads.queryText(for: until, calendar: calendar), "received<=2026-10-02", "the day after, as the restriction")
        var folder = MailSearchQuery(text: "")
        folder.folderRefinerID = "R1"
        XCTAssertEqual(OWAMailPayloads.queryText(for: folder, calendar: calendar), "received>=1900-01-01")

        var text = MailSearchQuery(text: " release ")
        text.from = ["a@example.com"]
        XCTAssertEqual(OWAMailPayloads.queryText(for: text, calendar: calendar), "release", "with words, filters stay refiners only")
    }

    /// Refiners mean "and": two sender refiners ask for mail from both at once and find nothing
    /// (checked live). Several senders go into the query as one `OR` group, with or without words.
    func testSeveralSendersAreAnOrGroupInTheQueryNotRefiners() throws {
        var query = MailSearchQuery(text: " release ")
        query.from = ["a@example.com", "b@example.com"]
        query.hasAttachments = true
        XCTAssertEqual(OWAMailPayloads.refinerQueries(for: query), ["ShallowRefiner::SearchScope:hasattachment:true"])
        XCTAssertEqual(OWAMailPayloads.queryText(for: query, calendar: .current), "release (from:\"a@example.com\" OR from:\"b@example.com\")")

        query.text = "release OR релиз"
        XCTAssertEqual(OWAMailPayloads.queryText(for: query, calendar: .current), "(release OR релиз) (from:\"a@example.com\" OR from:\"b@example.com\")",
                       "the words' own OR must not swallow the senders")

        query.text = ""
        let request = try body(OWAMailPayloads.executeSearch(sessionID: "S", query: query, offset: 0, count: 25, calendar: .current, timeZoneID: zone))
        XCTAssertEqual(request["Query"] as? String, "(from:\"a@example.com\" OR from:\"b@example.com\") hasattachment:true")
        XCTAssertEqual((request["SearchRefiners"] as? [[String: Any]])?.count, 1, "only the attachments refiner")
    }

    // MARK: - EWS

    func testReplySOAPReferencesOriginalAndEscapes() {
        let soap = OWAMailPayloads.createMessageSOAP(MailOutgoing(
            kind: .replyAll,
            reference: MailItemRef(id: "ID&1", changeKey: "CK\"2"),
            to: ["a@example.com"],
            cc: [],
            subject: "",
            body: "Hi <team>\n\nThanks & bye ]]>"
        ))
        XCTAssertTrue(soap.contains(#"MessageDisposition="SendAndSaveCopy""#))
        XCTAssertTrue(soap.contains(#"<t:DistinguishedFolderId Id="sentitems"/>"#))
        XCTAssertTrue(soap.contains("<t:ReplyAllToItem>"))
        XCTAssertTrue(soap.contains(#"<t:ReferenceItemId Id="ID&amp;1" ChangeKey="CK&quot;2"/>"#))
        XCTAssertTrue(soap.contains("<div>Hi &lt;team&gt;</div><div><br></div><div>Thanks &amp; bye ]]&gt;</div>"))
        XCTAssertFalse(soap.contains("<t:Subject>"), "an empty subject keeps the server's RE:")
        // Schema order: recipients before the reference, the reference before the new body.
        let to = soap.range(of: "<t:ToRecipients>")!.lowerBound
        let ref = soap.range(of: "<t:ReferenceItemId")!.lowerBound
        let body = soap.range(of: "<t:NewBodyContent")!.lowerBound
        XCTAssertTrue(to < ref && ref < body)
    }

    func testPlainBodiesAndSignaturesForBothTransports() throws {
        for kind in [MailOutgoing.Kind.new, .reply, .replyAll, .forward] {
            let item = MailOutgoing(kind: kind, reference: kind == .new ? nil : MailItemRef(id: "id", changeKey: "key"),
                                    to: ["test@example.org"], cc: [], subject: "Test", body: "A & B < C",
                                    bodyFormat: .text, signature: try MCPMailHTML("<b>Name</b>"))
            let soap = OWAMailPayloads.createMessageSOAP(item)
            XCTAssertTrue(soap.contains("BodyType=\"Text\"><![CDATA[A & B < C\n\nName]]>"))
            let json = OWAMailPayloads.createMessageJSON(item, timeZoneID: "UTC")
            let container = try XCTUnwrap(json["Body"] as? [String: Any])
            let message = try XCTUnwrap((container["Items"] as? [[String: Any]])?.first)
            let value = try XCTUnwrap(message[kind == .new ? "Body" : "NewBodyContent"] as? [String: Any])
            XCTAssertEqual(value["BodyType"] as? String, "Text")
            XCTAssertEqual(value["Value"] as? String, "A & B < C\n\nName")
        }
    }

    func testNewDraftIsSavedNotSent() {
        let soap = OWAMailPayloads.createMessageSOAP(MailOutgoing(
            kind: .new, reference: nil, to: ["a@example.com"], cc: ["b@example.com"], subject: "Plan <v2>", body: "x", send: false
        ))
        XCTAssertTrue(soap.contains(#"MessageDisposition="SaveOnly""#))
        XCTAssertTrue(soap.contains(#"<t:DistinguishedFolderId Id="drafts"/>"#))
        XCTAssertTrue(soap.contains("<t:Message><t:Subject>Plan &lt;v2&gt;</t:Subject>"))
        XCTAssertTrue(soap.contains("<t:CcRecipients><t:Mailbox><t:EmailAddress>b@example.com</t:EmailAddress></t:Mailbox></t:CcRecipients>"))
    }

    // MARK: - OWA JSON sending (EWS not published)

    func testNewMessageJSONMatchesOWAsOwnSend() throws {
        let payload = OWAMailPayloads.createMessageJSON(MailOutgoing(
            kind: .new, reference: nil, to: ["a@example.com"], cc: ["b@example.com"], subject: " Plan <v2> ", body: "x"
        ), timeZoneID: zone)
        XCTAssertEqual(payload["__type"] as? String, "CreateItemJsonRequest:#Exchange")
        let body = try body(payload)
        XCTAssertEqual(body["MessageDisposition"] as? String, "SendAndSaveCopy")
        XCTAssertEqual(body["ComposeOperation"] as? String, "newMail")
        let item = try XCTUnwrap((body["Items"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["__type"] as? String, "Message:#Exchange")
        XCTAssertEqual(item["Subject"] as? String, "Plan <v2>", "JSON needs no escaping")
        XCTAssertEqual((item["ToRecipients"] as? [[String: Any]])?.first?["EmailAddress"] as? String, "a@example.com")
        XCTAssertEqual((item["CcRecipients"] as? [[String: Any]])?.first?["RoutingType"] as? String, "SMTP")
        let html = try XCTUnwrap((item["Body"] as? [String: Any])?["Value"] as? String)
        XCTAssertTrue(html.contains("<div>x</div>"))
    }

    func testDraftJSONIsSavedNotSent() throws {
        let body = try body(OWAMailPayloads.createMessageJSON(MailOutgoing(
            kind: .new, reference: nil, to: [], cc: [], subject: "", body: "x", send: false
        ), timeZoneID: zone))
        XCTAssertEqual(body["MessageDisposition"] as? String, "SaveOnly")
        let item = try XCTUnwrap((body["Items"] as? [[String: Any]])?.first)
        XCTAssertNil(item["Subject"])
        XCTAssertNil(item["ToRecipients"])
    }

    func testReplyAllJSONReferencesOriginal() throws {
        let body = try body(OWAMailPayloads.createMessageJSON(MailOutgoing(
            kind: .replyAll, reference: MailItemRef(id: "ID1", changeKey: "CK2"), to: [], cc: [], subject: "", body: "Hi <team>"
        ), timeZoneID: zone))
        XCTAssertNil(body["ComposeOperation"])
        let item = try XCTUnwrap((body["Items"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["__type"] as? String, "ReplyAllToItem:#Exchange")
        XCTAssertEqual((item["ReferenceItemId"] as? [String: Any])?["Id"] as? String, "ID1")
        XCTAssertEqual((item["ReferenceItemId"] as? [String: Any])?["ChangeKey"] as? String, "CK2")
        XCTAssertNil(item["Subject"], "an empty subject keeps the server's RE:")
        XCTAssertNil(item["ToRecipients"], "no recipients keep the reply's own")
        let html = try XCTUnwrap((item["NewBodyContent"] as? [String: Any])?["Value"] as? String)
        XCTAssertTrue(html.contains("<div>Hi &lt;team&gt;</div>"))
    }

    func testSendDraftJSONSendsTheReviewedVersion() throws {
        let body = try body(OWAMailPayloads.sendDraftJSON(MailItemRef(id: "D1", changeKey: "CK"), kind: .forward, timeZoneID: zone))
        XCTAssertEqual(body["__type"] as? String, "UpdateItemRequest:#Exchange")
        XCTAssertEqual(body["MessageDisposition"] as? String, "SendAndSaveCopy")
        XCTAssertEqual(body["ConflictResolution"] as? String, "AlwaysOverwrite")
        XCTAssertEqual(body["ComposeOperation"] as? String, "forward", "as OWA sent a forward (HAR 2026-12-09)")
        let unknown = try self.body(OWAMailPayloads.sendDraftJSON(MailItemRef(id: "D1", changeKey: nil), kind: nil, timeZoneID: zone))
        XCTAssertNil(unknown["ComposeOperation"])
        let change = try XCTUnwrap((body["ItemChanges"] as? [[String: Any]])?.first)
        XCTAssertEqual((change["ItemId"] as? [String: Any])?["ChangeKey"] as? String, "CK")
    }

    func testInlineAttachmentsAndDeleteJSON() throws {
        let image = MailInlineImage(contentID: "c1@owawidget", name: "a.png", contentType: "image/png", data: Data([1, 2, 3]))
        let attach = try body(OWAMailPayloads.createInlineAttachmentsJSON(parent: MailItemRef(id: "D1", changeKey: nil), images: [image], timeZoneID: zone))
        let file = try XCTUnwrap((attach["Attachments"] as? [[String: Any]])?.first)
        XCTAssertEqual(file["__type"] as? String, "FileAttachment:#Exchange")
        XCTAssertEqual(file["ContentId"] as? String, "c1@owawidget")
        XCTAssertEqual(file["IsInline"] as? Bool, true)
        XCTAssertEqual(file["Content"] as? String, "AQID")
        XCTAssertNil((attach["ParentItemId"] as? [String: Any])?["ChangeKey"])

        let delete = try body(OWAMailPayloads.deleteDraftJSON(MailItemRef(id: "D1", changeKey: "CK"), timeZoneID: zone))
        XCTAssertEqual(delete["DeleteType"] as? String, "HardDelete")
    }

    func testSendingResponsesParse() throws {
        let saved = try JSONSerialization.jsonObject(with: Data(#"""
        {"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"NoError","Items":[{"__type":"Message:#Exchange","ItemId":{"Id":"D1","ChangeKey":"CK1"}}]}]}}}
        """#.utf8))
        XCTAssertEqual(OWAMailParsers.createdItemRef(fromJSON: saved), MailItemRef(id: "D1", changeKey: "CK1"))
        // What OWA answered to a message it sent (HAR 2026-12-09).
        let sent = try JSONSerialization.jsonObject(with: Data(#"""
        {"Body":{"ResponseMessages":{"Items":[{"__type":"ItemInfoResponseMessage:#Exchange","ResponseCode":"NoError","ResponseClass":"Success","Items":[null]}]}}}
        """#.utf8))
        XCTAssertNil(OWAMailParsers.createdItemRef(fromJSON: sent))
        let attached = try JSONSerialization.jsonObject(with: Data(#"""
        {"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"NoError","Attachments":[
          {"AttachmentId":{"Id":"A1","RootItemId":"D1","RootItemChangeKey":"CK2"}},
          {"AttachmentId":{"Id":"A2","RootItemId":"D1","RootItemChangeKey":"CK3"}}]}]}}}
        """#.utf8))
        XCTAssertEqual(OWAMailParsers.attachmentRootItemRef(fromJSON: attached), MailItemRef(id: "D1", changeKey: "CK3"))
    }
}

final class OWAPreferringOWATests: XCTestCase {
    private func client() throws -> OWAClient {
        try OWAClient(serverURL: "https://owa.example.invalid", username: "tester", password: "unused")
    }

    private func run(_ client: OWAClient, readOnly: Bool = false, failing error: Error) async -> (result: String?, ewsCalls: Int) {
        var ewsCalls = 0
        let result = try? await client.preferringOWA("Test", readOnly: readOnly) { () async throws -> String in
            throw error
        } ews: { () async throws -> String in
            ewsCalls += 1
            return "ews"
        }
        return (result, ewsCalls)
    }

    func testOWAAnswerIsUsedWithoutEWS() async throws {
        var ewsCalls = 0
        let result = try await client().preferringOWA("Test") { "owa" } ews: { ewsCalls += 1; return "ews" }
        XCTAssertEqual(result, "owa")
        XCTAssertEqual(ewsCalls, 0)
    }

    func testRefusedJSONRequestGoesToEWS() async throws {
        let client = try client()
        for error: Error in [
            OWAError.httpError(404, "<html>"),
            OWAError.httpError(400, ""),
            OWAError.httpError(500, "Cannot deserialize CreateItemJsonRequest"),
            OWAError.ewsError("ErrorSchemaValidation"),
        ] {
            let outcome = await run(client, failing: error)
            XCTAssertEqual(outcome.result, "ews", "\(error)")
        }
    }

    func testChangeThatMayHaveWorkedIsNotRepeatedThroughEWS() async throws {
        let client = try client()
        for error: Error in [
            OWAError.httpError(500, "Internal error"),
            OWAError.ewsError("ErrorStaleObject"),
            MailError.sendUncertain,
            URLError(.timedOut),
        ] {
            let outcome = await run(client, failing: error)
            XCTAssertNil(outcome.result, "\(error)")
            XCTAssertEqual(outcome.ewsCalls, 0, "\(error)")
        }
    }

    func testReadOnlyFallsBackOnAnyFailureButSignIn() async throws {
        let client = try client()
        let broken = await run(client, readOnly: true, failing: OWAError.invalidResponse)
        XCTAssertEqual(broken.result, "ews")
        let signIn = await run(client, readOnly: true, failing: OWAError.httpError(401, ""))
        XCTAssertEqual(signIn.ewsCalls, 0, "a second sign-in attempt only counts toward a lockout")
    }
}

final class OWAJSONMeetingPayloadsTests: XCTestCase {
    private let moscow = OWAServerTimeZone(windowsID: "Russian Standard Time", zone: TimeZone(identifier: "Europe/Moscow")!)

    private func body(_ payload: [String: Any]) throws -> [String: Any] {
        let text = OWAClient.serializeJSONTypeFirst(payload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        return try XCTUnwrap(json["Body"] as? [String: Any])
    }

    func testMeetingMatchesOWAsCreateCalendarEvent() throws {
        let start = ISO8601DateFormatter().date(from: "2026-12-09T08:00:00Z")!
        let payload = OWACreateCalendarEventPayload.createItemJSON(
            title: "Тест", agenda: "", location: " Room 1 ", start: start, end: start.addingTimeInterval(1800),
            requiredAttendees: [ResolvedAttendee(displayName: "A", email: "a@example.com", jobTitle: nil)],
            timeZone: moscow, clientSeriesID: "s1"
        )
        let header = try XCTUnwrap(payload["Header"] as? [String: Any])
        XCTAssertEqual(header["RequestServerVersion"] as? String, "V2017_08_18")
        let body = try body(payload)
        XCTAssertEqual(body["SendMeetingInvitations"] as? String, "SendToAllAndSaveCopy")
        let folder = try XCTUnwrap((body["SavedItemFolderId"] as? [String: Any])?["BaseFolderId"] as? [String: Any])
        XCTAssertEqual(folder["Id"] as? String, "calendar")
        let item = try XCTUnwrap((body["Items"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["__type"] as? String, "CalendarItem:#Exchange")
        XCTAssertEqual(item["Start"] as? String, "2026-12-09T11:00:00.000", "wall time in the header's zone")
        XCTAssertEqual(item["End"] as? String, "2026-12-09T11:30:00.000")
        XCTAssertEqual((item["Body"] as? [String: Any])?["Value"] as? String, "")
        XCTAssertEqual((item["Location"] as? [String: Any])?["DisplayName"] as? String, "Room 1")
        let attendee = try XCTUnwrap((item["RequiredAttendees"] as? [[String: Any]])?.first?["Mailbox"] as? [String: Any])
        XCTAssertEqual(attendee["EmailAddress"] as? String, "a@example.com")
        XCTAssertNil(item["OptionalAttendees"])
    }

    func testAppointmentWithoutAttendeesSendsNothing() throws {
        let body = try body(OWACreateCalendarEventPayload.createItemJSON(
            title: "x", agenda: "Plan", location: "", start: Date(), end: Date(), requiredAttendees: [], timeZone: moscow
        ))
        XCTAssertEqual(body["SendMeetingInvitations"] as? String, "SendToNone")
        let item = try XCTUnwrap((body["Items"] as? [[String: Any]])?.first)
        XCTAssertTrue(((item["Body"] as? [String: Any])?["Value"] as? String)?.contains("<div>Plan</div>") == true)
    }

    func testMeetingRemovalJSON() throws {
        let cancel = try XCTUnwrap(OWAMeetingRemovalPayload.json(itemId: "I1", changeKey: "CK", mode: .cancelForAttendees, message: " Sorry ", timeZoneID: "UTC"))
        XCTAssertEqual(cancel.action, "CreateItem")
        let cancelBody = try body(cancel.payload)
        XCTAssertEqual(cancelBody["MessageDisposition"] as? String, "SendAndSaveCopy")
        let item = try XCTUnwrap((cancelBody["Items"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["__type"] as? String, "CancelCalendarItem:#Exchange")
        XCTAssertEqual((item["ReferenceItemId"] as? [String: Any])?["ChangeKey"] as? String, "CK")
        XCTAssertEqual((item["NewBodyContent"] as? [String: Any])?["Value"] as? String, "Sorry")

        let delete = try XCTUnwrap(OWAMeetingRemovalPayload.json(itemId: "I1", changeKey: nil, mode: .deleteSilently, message: "x", timeZoneID: "UTC"))
        XCTAssertEqual(delete.action, "DeleteItem")
        let deleteBody = try body(delete.payload)
        XCTAssertEqual(deleteBody["DeleteType"] as? String, "MoveToDeletedItems")
        XCTAssertEqual(deleteBody["SendMeetingCancellations"] as? String, "SendToNone")

        XCTAssertNil(OWAMeetingRemovalPayload.json(itemId: "I1", changeKey: nil, mode: .decline, message: "", timeZoneID: "UTC"),
                     "a decline is RespondToCalendarEvent")
    }

    func testCategoryListFromJSON() throws {
        let xml = #"<?xml version="1.0"?><categories><category name="Red one" color="0"/><category name="Plain" color="-1"/></categories>"#
        let json: [String: Any] = ["Body": ["ResponseMessages": ["Items": [[
            "ResponseCode": "NoError",
            "UserConfiguration": ["XmlData": Data(xml.utf8).base64EncodedString()],
        ]]]]]
        XCTAssertEqual(OWACategoryListParser.colors(fromJSON: json), ["red one": 0, "plain": -1])
        XCTAssertNil(OWACategoryListParser.colors(fromJSON: ["Body": [:]]))
    }

    func testResolveNamesFromJSON() throws {
        let json = try JSONSerialization.jsonObject(with: Data(#"""
        {"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"NoError","ResolutionSet":{"Resolutions":[{
          "Mailbox":{"Name":"u_alias","EmailAddress":"Ann@example.com","MailboxType":"Mailbox"},
          "Contact":{"DisplayName":"Ann Lee","JobTitle":"Lead","Department":"IT","OfficeLocation":"5-01",
            "PhysicalAddresses":[{"Key":"Business","City":"Moscow"}],
            "EmailAddresses":[{"Key":"EmailAddress1","Value":"SMTP:ann.lee@example.com"}],
            "ManagerMailbox":{"Mailbox":{"Name":"Bob","EmailAddress":"bob@example.com"}},
            "DirectReports":[{"Mailbox":{}},{"Mailbox":{}}]}}]}}]}}}
        """#.utf8))
        let profile = try XCTUnwrap(try OWAResolveNamesParser.profile(fromJSON: json, email: "ann.lee@example.com"))
        XCTAssertEqual(profile.name, "Ann Lee")
        XCTAssertEqual(profile.title, "Lead")
        XCTAssertEqual(profile.city, "Moscow")
        XCTAssertEqual(profile.manager?.email, "bob@example.com")
        XCTAssertEqual(profile.directReportsCount, 2)

        let nobody = try JSONSerialization.jsonObject(with: Data(#"{"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"ErrorNameResolutionNoResults"}]}}}"#.utf8))
        XCTAssertNil(try OWAResolveNamesParser.profile(fromJSON: nobody, email: "x@example.com"))
        XCTAssertThrowsError(try OWAResolveNamesParser.profile(fromJSON: ["Body": [:]], email: "x@example.com"),
                             "an unknown shape goes to EWS, not to 'nobody'")
    }
}
