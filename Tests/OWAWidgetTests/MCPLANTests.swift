import CryptoKit
import Foundation
import XCTest
@testable import OWAWidget

@MainActor
final class MCPLANTests: XCTestCase {
    func testSuggestedServerAddress() async {
        let local = ["10.0.0.3", "172.20.2.1"]
        XCTAssertEqual(LANConfig.suggestedHost(for: "", local: []), "")
        for peer in ["", "192.168.", "127.0.0.1", "10.0.0.1,10.0.0.2"] {
            XCTAssertEqual(LANConfig.suggestedHost(for: peer, local: local), local.first)
        }
        let assigned = LANConfig.localAddresses()
        XCTAssertEqual(Set(assigned).count, assigned.count)
        for ip in assigned {
            XCTAssertEqual(LANConfig.addresses(ip), [ip])
        }
    }

    func testAddressesAndHTTP() async throws {
        XCTAssertEqual(LANConfig.addresses("10.0.0.3, 172.20.2.1"), ["10.0.0.3", "172.20.2.1"])
        for bad in ["0.0.0.0", "127.0.0.1", "10.1", "192.168.3.2,", "8.8.8.8", "10.0.0.2,10.0.0.2"] {
            XCTAssertNil(LANConfig.addresses(bad))
        }
        let host = "10.0.0.3"
        let head = "POST /mcp?codemode=false HTTP/1.1\r\nHost: \(host):8805\r\nContent-Type: application/json\r\nContent-Length: 2\r\n"
        func parse(_ raw: String) throws -> LANRequest? {
            try LANRequest.parse(Data(raw.utf8), host: host)
        }
        let part = try parse(head + "\r\n{")
        XCTAssertNil(part)
        let request = try parse(head + "\r\n{}")
        XCTAssertEqual(request?.path, "/mcp")
        for extra in ["Origin: null", "X-Forwarded-For: x", "Transfer-Encoding: chunked", "Content-Length: 2", "Host: x"] {
            XCTAssertThrowsError(try parse(head + extra + "\r\n\r\n{}"))
        }
        XCTAssertThrowsError(try parse(head.replacingOccurrences(of: host, with: "example.com") + "\r\n{}"))
        XCTAssertThrowsError(try parse(head + "\r\n{}{}"))
    }

    func testPairingAndRevocation() async throws {
        var saved: LANConfig?
        let lan = MCPLAN(load: { nil }, persist: { saved = $0; return true })
        let token = String(repeating: "a", count: 64)
        let hash = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        let request = LANRequest(path: "/pair", authorization: nil, body: Data("{\"digest\":\"\(hash)\"}".utf8))
        XCTAssertEqual(lan.pair(request).status, 403)
        lan.open()
        XCTAssertEqual(lan.pair(request).status, 200)
        XCTAssertEqual(lan.pair(request).status, 403)
        let first = try XCTUnwrap(lan.pending)
        XCTAssertEqual(first.code.count, 6)
        lan.cancel()
        XCTAssertFalse(lan.approve(first.id, mail: true))
        lan.open()
        XCTAssertEqual(lan.pair(request).status, 200)
        let second = try XCTUnwrap(lan.pending)
        XCTAssertFalse(lan.approve(first.id, mail: true))
        XCTAssertTrue(lan.approve(second.id, mail: false))
        let grant = try XCTUnwrap(saved)
        XCTAssertFalse(grant.mail)
        XCTAssertTrue(grant.accepts("Bearer " + token, now: Date()))
        XCTAssertFalse(grant.accepts("Bearer " + hash, now: Date()))
        XCTAssertFalse(grant.accepts("Bearer " + token, now: grant.expires))
        lan.configure(LANConfig())
        XCTAssertFalse(lan.config.accepts("Bearer " + token, now: Date()))
    }

    func testUploads() async throws {
        let file: JSONValue = ["name":"sample.txt", "base64":"YWJj"]
        let files = try LANUpload.files(.array([file]))
        XCTAssertEqual(files.first?.data, Data("abc".utf8))
        XCTAssertFalse(LANProtocol.allowsAttachments(["attachments":[["path":"/tmp/test"]]]))
        XCTAssertFalse(LANProtocol.allowsAttachments(["attachments":[["attachment_id":"x", "path":"/tmp/test"]]]))
        XCTAssertTrue(LANProtocol.allowsAttachments(["attachments":[["attachment_id":"x"]]]))
        XCTAssertThrowsError(try LANUpload.files(.array([file, file])))
        XCTAssertThrowsError(try LANUpload.files([["name":"../file", "base64":"YQ=="]]))
        XCTAssertThrowsError(try LANUpload.files([["name":"file", "base64":"?"]]))
        let schema = LANProtocol.networkTool(MCPToolRegistry.prepareMailTool).inputSchema
        XCTAssertNil(schema["properties"]?["attachment_paths"])
        XCTAssertNotNil(schema["properties"]?["attachment_files"])
    }

    func testRemoteDispatch() async throws {
        let service = CalendarService(
            providers: [], eventCacheStore: EmptyEventCacheStore(), notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(), loadPersistedAccounts: false, startBackgroundTasks: false
        )
        let snapshot = MCPSettingsSnapshot(MCPSettings(serverEnabled: true))
        let base = MCPToolbox(calendarTools: MCPCalendarTools(calendarService: service), settings: snapshot) { _, _, _ in }
        func request(_ name: String, _ arguments: JSONValue = [:]) async -> LANResponse {
            let input: JSONValue = ["jsonrpc":"2.0", "method":"tools/call", "id":1,
                                    "params":["name":.string(name), "arguments":arguments]]
            return await LANProtocol.dispatch(JSONLine.encode(input), peer: "10.0.0.2", mail: false, base: base)
        }
        let status = await request("get_status")
        XCTAssertEqual(JSONLine.decode(status.body)?["result"]?["isError"], .bool(false))
        let review = await request(LANProtocol.review.name)
        XCTAssertNotNil(JSONLine.decode(review.body)?["error"])
        let path = await request("get_status", ["attachment_paths":["/tmp/file"]])
        XCTAssertEqual(JSONLine.decode(path.body)?["result"]?["isError"], .bool(true))
        snapshot.update(MCPSettings())
        let disabled = await request("get_status")
        XCTAssertEqual(disabled.status, 403)
    }
}
