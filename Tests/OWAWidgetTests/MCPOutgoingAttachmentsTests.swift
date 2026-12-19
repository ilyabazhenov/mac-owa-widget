import XCTest
@testable import OWAWidget

final class MCPOutgoingAttachmentsTests: XCTestCase {
    private func file(_ name: String, _ bytes: [UInt8]) -> MCPOutgoingAttachment {
        MCPOutgoingAttachment(
            file: MailOutgoingFile(name: name, contentType: MailOutgoingFile.contentType(forName: name), data: Data(bytes)),
            origin: .mailbox
        )
    }

    func testProgramsAreFlagged() {
        XCTAssertEqual(file("install.pkg", [0x78, 0x61]).warnings, [.program])
        XCTAssertEqual(file("run.sh", Array("#!/bin/sh".utf8)).warnings, [.program])
        XCTAssertEqual(file("tool", [0xCF, 0xFA, 0xED, 0xFE]).warnings, [.program])
        XCTAssertEqual(file("notes.txt", Array("hello".utf8)).warnings, [])
    }

    func testDisguisedFilesAreFlagged() {
        XCTAssertEqual(file("report.pdf", [0xCF, 0xFA, 0xED, 0xFE]).warnings, [.program, .typeMismatch])
        XCTAssertEqual(file("photo.jpg", Array("%PDF-1.7".utf8)).warnings, [.typeMismatch])
        XCTAssertEqual(file("plan.docx", [0x50, 0x4B, 0x03, 0x04]).warnings, [])
        XCTAssertEqual(file("plan.pdf", Array("%PDF-1.4".utf8)).warnings, [])
        // Unknown contents or names pass: a CSV starts with anything.
        XCTAssertEqual(file("data.csv", Array("a,b".utf8)).warnings, [])
        XCTAssertEqual(file("blob.dat", [0x50, 0x4B, 0x03, 0x04]).warnings, [])
    }

    func testDisplayFolder() {
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertEqual(MCPAttachmentPathPolicy.displayFolder(of: URL(fileURLWithPath: "/Users/someone/Documents/q.pdf"), home: home), "~/Documents")
        XCTAssertEqual(MCPAttachmentPathPolicy.displayFolder(of: URL(fileURLWithPath: "/Users/someone/q.pdf"), home: home), "~")
    }
}
