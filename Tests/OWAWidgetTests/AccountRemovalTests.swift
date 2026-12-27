import Foundation
import XCTest
@testable import OWAWidget

@MainActor
final class AccountRemovalTests: XCTestCase {
    private let owner = UUID()

    private func draft() -> MailComposeRequest {
        MailComposeRequest(kind: .new, original: nil, to: ["a@example.org"], cc: [],
                           subject: "Unsent", body: "Keep me",
                           mailbox: MailboxIdentity(CalendarAccount(id: owner, displayName: "A", serverURL: "", email: "")))
    }

    func testOpenDraftBlocksOwnerBeforeAndAfterConfirmation() {
        let request = draft()
        for confirmed in [false, true] {
            XCTAssertEqual(AccountRemovalStep(accountID: owner, confirmed: confirmed, draft: request),
                           .reviewDraft(request.id))
        }
    }

    func testDraftOpenedDuringConfirmationRequiresANewDecision() {
        XCTAssertEqual(AccountRemovalStep(accountID: owner, confirmed: false, draft: nil), .confirm)
        let request = draft()
        XCTAssertEqual(AccountRemovalStep(accountID: owner, confirmed: true, draft: request),
                       .reviewDraft(request.id))
        // Closing the editor never resumes the previous removal automatically.
        XCTAssertEqual(AccountRemovalStep(accountID: owner, confirmed: false, draft: nil), .confirm)
        XCTAssertEqual(AccountRemovalStep(accountID: owner, confirmed: true, draft: nil), .remove)
    }

    func testAnotherAccountStillUsesNormalConfirmation() {
        let other = UUID()
        let request = draft()
        XCTAssertEqual(AccountRemovalStep(accountID: other, confirmed: false, draft: request), .confirm)
        XCTAssertEqual(AccountRemovalStep(accountID: other, confirmed: true, draft: request), .remove)
    }
}
