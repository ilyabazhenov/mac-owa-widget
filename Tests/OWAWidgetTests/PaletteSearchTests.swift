import XCTest
@testable import OWAWidget

final class PaletteSearchTests: XCTestCase {
    let sync = PaletteRow(action: .sync, icon: "", title: "Sync")
    let meeting = PaletteRow(action: .event("1"), icon: "", title: "Project Budget", keywords: "Alex")
    let person = PaletteRow(action: .contact("a@example.org"), icon: "", title: "Алёна", detail: "a@example.org")
    let mail = PaletteRow(action: .conversation("1", folder: .distinguished(.inbox)), icon: "", title: "Budget", detail: "Alex")

    private func results(_ query: String, enabled: Bool = true, presenting: Bool = false) -> [PaletteAction] {
        PaletteSearch(query).results(commands: [sync], events: [meeting], people: [person], mail: enabled ? [mail, mail] : [],
                                     searchMailboxTitle: enabled ? "Search" : nil, presenting: presenting).map(\.id)
    }

    func testMultiWordSearchUsesDetailAndKeywordsAndRemovesDuplicateThreads() {
        XCTAssertEqual(results("  alex BUDGET "), [.event("1"), .conversation("1", folder: .distinguished(.inbox)), .searchMailbox("alex BUDGET")])
    }

    func testEmptySearchShowsOnlyActionsAndMeetings() {
        XCTAssertEqual(results(" \n "), [.sync, .event("1")])
    }

    func testOnlyExplicitDirectorySearchReachesServer() {
        XCTAssertNil(PaletteSearch("alex@example.org").directoryQuery)
        XCTAssertNil(PaletteSearch("@a").directoryQuery)
        XCTAssertEqual(PaletteSearch(" @ alex ").directoryQuery, "alex")
        XCTAssertEqual(results("@алена"), [person.id])
        XCTAssertTrue(results("@budget").isEmpty)
    }

    func testPrivacyModeDoesNotExposeAnyResult() {
        XCTAssertTrue(results("alex", presenting: true).isEmpty)
        XCTAssertTrue(results("@", presenting: true).isEmpty)
        XCTAssertTrue(results("", presenting: true).isEmpty)
    }

    func testMailDisabledOmitsMailboxAction() {
        XCTAssertEqual(results("budget", enabled: false), [meeting.id])
    }

    func testSameThreadInDifferentFoldersRetainsBothDestinations() {
        let deleted = PaletteRow(action: .conversation("1", folder: .distinguished(.deleteditems)),
                                 icon: "", title: "Budget")
        let message = PaletteRow(action: .message("1", folder: .id("custom")), icon: "", title: "Budget")
        let rows = PaletteSearch("budget").results(commands: [], events: [], people: [],
            mail: [mail, deleted, deleted, message], searchMailboxTitle: nil, presenting: false)
        XCTAssertEqual(rows.map(\.id), [mail.id, deleted.id, message.id])
    }

    func testArrowNavigationWrapsAndHandlesNoResults() {
        let rows = [sync, meeting, person]
        XCTAssertEqual(PaletteSearch.moved(from: sync.id, by: -1, in: rows), person.id)
        XCTAssertEqual(PaletteSearch.moved(from: person.id, by: 1, in: rows), sync.id)
        XCTAssertNil(PaletteSearch.moved(from: nil, by: 1, in: []))
    }
}
