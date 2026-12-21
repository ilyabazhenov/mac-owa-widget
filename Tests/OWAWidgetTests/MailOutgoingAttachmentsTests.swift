import XCTest
@testable import OWAWidget

final class MailOutgoingAttachmentsTests: XCTestCase {
    /// A file named after the content marker must not get the bytes in its name.
    func testMarkerInNameNeverReceivesTheContent() throws {
        let marker = OWAMailPayloads.attachmentContentMarker
        let file = MailOutgoingFile(name: marker + ".txt", contentType: "text/plain", data: Data("hello".utf8))
        let parent = MailItemRef(id: "DRAFT", changeKey: nil)
        let soap = OWAMailPayloads.createFileAttachmentSOAP(parent: parent, file: file)
        let body = String(decoding: OWAClient.insertingRawContent(Data("aGVsbG8=".utf8), into: Data(soap.utf8)), as: UTF8.self)
        XCTAssertTrue(body.contains("<t:Content>aGVsbG8=</t:Content>"), body)
        XCTAssertFalse(body.contains(marker))
        let json = OWAClient.serializeJSONTypeFirst(OWAMailPayloads.createFileAttachmentJSON(parent: parent, file: file, timeZoneID: "UTC"))
        XCTAssertEqual(json.components(separatedBy: marker).count, 2, "the marker stands once, for the content")
    }

    private let ref = MailItemRef(id: "draft-1", changeKey: "ck")

    func testFileAttachmentJSONCarriesBase64AsItIs() throws {
        let file = MailOutgoingFile(name: "отчёт \"Q4\".pdf", contentType: "application/pdf", data: Data(repeating: 0xFB, count: 3000))
        let payload = OWAMailPayloads.createFileAttachmentJSON(parent: ref, file: file, timeZoneID: "UTC")
        let skeleton = Data(OWAClient.serializeJSONTypeFirst(payload).utf8)
        let body = OWAClient.insertingRawContent(file.data.base64EncodedData(), into: skeleton)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let attachments = try XCTUnwrap((json["Body"] as? [String: Any])?["Attachments"] as? [[String: Any]])
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments[0]["IsInline"] as? Bool, false)
        XCTAssertNil(attachments[0]["ContentId"])
        XCTAssertEqual(attachments[0]["Name"] as? String, "отчёт \"Q4\".pdf")
        XCTAssertEqual(attachments[0]["Content"] as? String, file.data.base64EncodedString())
    }

    func testFileAttachmentSOAPCarriesBase64AndEscapesTheName() {
        let file = MailOutgoingFile(name: "a<b>&c.txt", contentType: "text/plain", data: Data("hello".utf8))
        let skeleton = Data(OWAMailPayloads.createFileAttachmentSOAP(parent: ref, file: file).utf8)
        let body = String(decoding: OWAClient.insertingRawContent(file.data.base64EncodedData(), into: skeleton), as: UTF8.self)
        XCTAssertTrue(body.contains("<t:Content>aGVsbG8=</t:Content>"))
        XCTAssertTrue(body.contains("<t:Name>a&lt;b&gt;&amp;c.txt</t:Name>"))
        XCTAssertTrue(body.contains("<t:IsInline>false</t:IsInline>"))
        XCTAssertFalse(body.contains(OWAMailPayloads.attachmentContentMarker))
    }

    func testBodyWithoutMarkerIsUnchanged() {
        let body = Data("{\"a\":1}".utf8)
        XCTAssertEqual(OWAClient.insertingRawContent(Data("xyz".utf8), into: body), body)
        XCTAssertEqual(OWAClient.insertingRawContent(nil, into: body), body)
    }

    func testRemovedForwardAttachmentsMatchByNameSizeAndOrder() {
        func info(_ id: String, _ name: String, _ size: Int, inline: Bool = false) -> MailAttachmentInfo {
            MailAttachmentInfo(id: id, name: name, contentType: "application/pdf", size: size, isInline: inline, contentID: nil, isItemAttachment: false)
        }
        let removed = [info("o2", "scan.pdf", 200), info("o3", "scan.pdf", 300)]
        let draft = [info("d0", "logo.png", 10, inline: true), info("d1", "scan.pdf", 100), info("d2", "scan.pdf", 200), info("d3", "scan.pdf", 300)]
        XCTAssertEqual(OWAMailPayloads.matchingAttachments(removed, in: draft), ["d2", "d3"])
        XCTAssertEqual(OWAMailPayloads.matchingAttachments([], in: draft), [])
        // Size changed by the server: by name, when no file of that name was kept.
        let resized = [info("d4", "plan.pdf", 410), info("d5", "note.pdf", 50)]
        XCTAssertEqual(OWAMailPayloads.matchingAttachments([info("o4", "plan.pdf", 400)], in: resized), ["d4"])
        let twins = [info("d6", "scan.pdf", 110), info("d7", "scan.pdf", 210)]
        XCTAssertEqual(OWAMailPayloads.matchingAttachments([info("o6", "scan.pdf", 100), info("o7", "scan.pdf", 200)], in: twins), ["d6", "d7"])
        // One of several files of that name, or none: refused, the wrong file would go out.
        XCTAssertNil(OWAMailPayloads.matchingAttachments([info("o", "scan.pdf", 999)], in: draft))
        XCTAssertNil(OWAMailPayloads.matchingAttachments([info("o", "other.pdf", 1)], in: draft))
        XCTAssertNil(OWAMailPayloads.matchingAttachments([removed[0], info("o", "other.pdf", 1)], in: draft))
    }

    func testTooLargeAnswers() {
        XCTAssertTrue(OWAClient.isMessageTooLarge(OWAError.httpError(413, "")))
        XCTAssertTrue(OWAClient.isMessageTooLarge(OWAError.httpError(500, "System.Web.HttpException: Maximum request length exceeded.")))
        XCTAssertTrue(OWAClient.isMessageTooLarge(OWAError.ewsError("ErrorMessageSizeExceeded")))
        XCTAssertFalse(OWAClient.isMessageTooLarge(OWAError.httpError(500, "deserialize")))
        XCTAssertFalse(OWAClient.isMessageTooLarge(OWAError.ewsError("ErrorItemNotFound")))
    }

    func testBudgetCountsPicturesAndFiles() {
        var outgoing = MailOutgoing(kind: .new, reference: nil, to: ["a@b.c"], cc: [], subject: "s", body: RichText(""))
        XCTAssertFalse(outgoing.needsDraftFirst)
        outgoing.inlineImages = [MailInlineImage(name: "p.png", contentType: "image/png", data: Data(count: 1000))]
        outgoing.attachments = [MailOutgoingFile(name: "f.bin", contentType: "application/octet-stream", data: Data(count: 2000))]
        XCTAssertEqual(outgoing.attachmentBytes, 3000)
        XCTAssertTrue(outgoing.needsDraftFirst)
        XCTAssertEqual(MailOutgoingFile.contentType(forName: "x.pdf"), "application/pdf")
        XCTAssertEqual(MailOutgoingFile.contentType(forName: "noext"), "application/octet-stream")
    }
}
