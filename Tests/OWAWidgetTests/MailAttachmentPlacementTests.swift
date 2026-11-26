import XCTest
@testable import OWAWidget

final class MailAttachmentPlacementTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A download's temporary file, owner-only like URLSession's.
    private func download(_ text: String) throws -> URL {
        let file = folder.appendingPathComponent("CFNetworkDownload_\(UUID().uuidString).tmp")
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }

    private func permissions(_ url: URL) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? -1
    }

    func testPlacesANewFileWithOrdinaryPermissions() throws {
        let file = try download("new")
        let destination = folder.appendingPathComponent("report.pdf")

        try MailAttachmentPlacement.place(file, at: destination)

        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "new")
        XCTAssertEqual(try permissions(destination), 0o644)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testReplacesAnExistingFile() throws {
        let destination = folder.appendingPathComponent("report.pdf")
        try Data("old".utf8).write(to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        let file = try download("new")

        try MailAttachmentPlacement.place(file, at: destination)

        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "new")
        XCTAssertEqual(try permissions(destination), 0o644)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// The old file stays when the new one cannot be put in place.
    func testKeepsTheExistingFileWhenTheDownloadIsMissing() throws {
        let destination = folder.appendingPathComponent("report.pdf")
        try Data("old".utf8).write(to: destination)
        let missing = folder.appendingPathComponent("gone.tmp")

        XCTAssertThrowsError(try MailAttachmentPlacement.place(missing, at: destination))

        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "old")
    }
}
