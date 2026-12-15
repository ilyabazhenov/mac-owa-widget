import XCTest
@testable import OWAWidget

private func file(_ id: String, _ name: String, inline: Bool = false, message: Bool = false) -> MailAttachmentInfo {
    MailAttachmentInfo(id: id, name: name, contentType: "application/pdf", size: 10, isInline: inline, contentID: nil, isItemAttachment: message)
}

private func meeting(_ id: String = "m1", accountID: UUID = UUID(), hasAttachments: Bool = false, loaded: [MailAttachmentInfo]? = nil) -> CalendarEvent {
    let event = CalendarEvent(
        id: id, title: "Review", startDate: Date(), endDate: Date().addingTimeInterval(1800), location: nil, bodyPreview: nil,
        joinURL: nil, platform: .generic, isAllDay: false, organizer: nil, attendees: [], accountID: accountID, hasAttachments: hasAttachments
    )
    return loaded.map { event.withDetails(CalendarEventDetails(attendees: [], attachments: $0)) } ?? event
}

@MainActor
final class MeetingAttachmentsSectionTests: XCTestCase {
    private func section(_ state: MeetingDetailContentView.DetailsLoadState, _ event: CalendarEvent) -> MeetingAttachmentsSection {
        MeetingAttachmentsSection(state: state, event: event)
    }

    func testPaperclipFollowsTheFlagUntilFilesAreKnown() {
        XCTAssertTrue(meeting(hasAttachments: true).showsAttachments)
        XCTAssertFalse(meeting().showsAttachments)
        XCTAssertFalse(meeting(hasAttachments: true, loaded: [file("i1", "logo.png", inline: true)]).showsAttachments)
        XCTAssertTrue(meeting(loaded: [file("f1", "plan.pdf")]).showsAttachments)
    }

    func testUnflaggedMeetingShowsNothingUntilFilesAreKnown() {
        XCTAssertEqual(section(.loading, meeting()), .hidden)
        XCTAssertEqual(section(.failed, meeting()), .hidden)
        let files = [file("1", "a.pdf")]
        XCTAssertEqual(section(.loaded(CalendarEventDetails(attendees: [], attachments: files)), meeting()), .files(files))
    }

    func testFlaggedMeetingTellsThatItLoadsOrFailed() {
        XCTAssertEqual(section(.loading, meeting(hasAttachments: true)), .loading)
        XCTAssertEqual(section(.failed, meeting(hasAttachments: true)), .failed)
    }

    func testKnownFilesShowWhileDetailsReload() {
        let files = [file("1", "a.pdf")]
        XCTAssertEqual(section(.loading, meeting(hasAttachments: true, loaded: files)), .files(files))
        let picture = file("2", "image001.png", inline: true)
        for state in [MeetingDetailContentView.DetailsLoadState.loading, .failed] {
            XCTAssertEqual(section(state, meeting(hasAttachments: true, loaded: files + [picture])), .files(files))
        }
    }

    func testPicturesOfTheAgendaAreNotFiles() {
        let picture = file("1", "image001.png", inline: true), pdf = file("2", "a.pdf")
        XCTAssertEqual(section(.loaded(CalendarEventDetails(attendees: [], attachments: [picture])), meeting(hasAttachments: true)), .hidden)
        XCTAssertEqual(section(.loaded(CalendarEventDetails(attendees: [], attachments: [picture, pdf])), meeting()), .files([pdf]))
        XCTAssertEqual(section(.loaded(CalendarEventDetails(attendees: [], attachments: nil)), meeting()), .hidden)
    }

    func testFlaggedMeetingWithoutAListSaysSo() {
        let details = CalendarEventDetails(attendees: [], attachments: nil)
        XCTAssertEqual(section(.loaded(details), meeting(hasAttachments: true)), .failed)
        XCTAssertTrue(meeting(hasAttachments: true).withDetails(details).showsAttachments, "the paperclip stays")
        XCTAssertEqual(meeting().withDetails(details).detailedAttachments, [], "not asked again")
    }

    func testThreeFilesShowWholeFourFold() {
        let files = (1...4).map { file("\($0)", "\($0).pdf") }
        XCTAssertEqual(MeetingAttachmentsSection.visible(Array(files.prefix(3)), expanded: false).count, 3)
        XCTAssertEqual(MeetingAttachmentsSection.visible(files, expanded: false).count, 2)
        XCTAssertEqual(MeetingAttachmentsSection.visible(files, expanded: true).count, 4)
    }
}

@MainActor
final class MeetingAttachmentsModelTests: XCTestCase {
    private var folder: URL!
    private var shown: [URL] = []
    private var alerts: [[String]] = []
    private var popoverVisible = true

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var previews: URL { folder.appendingPathComponent("previews", isDirectory: true) }

    private func makeModel() -> MeetingAttachmentsModel {
        MeetingAttachmentsModel(
            previewDirectory: previews,
            isPopoverVisible: { [unowned self] in popoverVisible },
            showPreview: { [unowned self] in shown.append($0) },
            reportSaveFailure: { [unowned self] names, _ in alerts.append(names) }
        )
    }

    private let writes: MeetingAttachmentsModel.Download = { info, _, url in try Data(info.id.utf8).write(to: url) }

    private func previewCopies() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: previews.path)) ?? []
    }

    func testPreviewShowsTheDownloadedCopyUnderItsName() async throws {
        let model = makeModel(), event = meeting()
        model.cardDidAppear(event, in: .popover)
        await model.preview(file("f1", "../plan.pdf"), of: event, download: writes)
        let url = try XCTUnwrap(shown.first)
        XCTAssertTrue(url.path.hasPrefix(previews.path))
        XCTAssertFalse(url.lastPathComponent.contains("/"))
        XCTAssertEqual(try Data(contentsOf: url), Data("f1".utf8))
        XCTAssertNotNil(try url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertTrue(model.pending.isEmpty)
    }

    func testSecondClickWhileDownloadingStartsNothing() async {
        let model = makeModel(), event = meeting(), info = file("f1", "plan.pdf")
        model.cardDidAppear(event, in: .popover)
        var downloads = 0
        await model.preview(info, of: event) { _, _, url in
            downloads += 1
            XCTAssertEqual(model.pending, ["f1"])
            await model.preview(info, of: event) { _, _, _ in downloads += 1 }
            try Data().write(to: url)
        }
        XCTAssertEqual(downloads, 1)
        XCTAssertEqual(shown.count, 1)
    }

    func testPreviewDoesNotPopUpOnceItsCardIsGone() async {
        let event = meeting()
        for close in [{ (model: MeetingAttachmentsModel) in model.cardDidDisappear(event, in: .popover) },
                      { [unowned self] _ in popoverVisible = false },
                      { model in model.cardDidAppear(meeting("m2"), in: .popover) }] {
            popoverVisible = true
            let model = makeModel()
            model.cardDidAppear(event, in: .popover)
            await model.preview(file("f1", "plan.pdf"), of: event) { _, _, url in
                try Data().write(to: url)
                close(model)
            }
            XCTAssertTrue(shown.isEmpty)
            XCTAssertTrue(previewCopies().isEmpty, "the copy nobody sees is removed")
        }
    }

    func testNextCardAppearingFirstStaysShown() async {
        let model = makeModel(), first = meeting("m1"), second = meeting("m2")
        model.cardDidAppear(first, in: .popover)
        model.cardDidAppear(second, in: .popover)
        model.cardDidDisappear(first, in: .popover)
        await model.preview(file("f1", "plan.pdf"), of: second, download: writes)
        XCTAssertEqual(shown.count, 1)
    }

    func testAgendaShowsPreviewsWithoutThePopover() async {
        let model = makeModel(), event = meeting()
        popoverVisible = false
        model.cardDidAppear(event, in: .mailAgenda)
        await model.preview(file("f1", "plan.pdf"), of: event, download: writes)
        XCTAssertEqual(shown.count, 1)
        model.cardDidDisappear(event, in: .mailAgenda)
        await model.preview(file("f1", "plan.pdf"), of: event, download: writes)
        XCTAssertEqual(shown.count, 1, "the row was folded")
    }

    func testClosingAnotherPlaceKeepsThisMeetingShown() async {
        let model = makeModel(), card = meeting("m1"), row = meeting("m2")
        model.cardDidAppear(card, in: .popover)
        model.cardDidAppear(row, in: .mailAgenda)
        await model.preview(file("f2", "b.pdf"), of: row) { _, _, _ in throw URLError(.timedOut) }
        model.cardDidDisappear(card, in: .popover)
        XCTAssertNotNil(model.failures["f2"], "an error goes with its own meeting")
        await model.preview(file("f2", "b.pdf"), of: row, download: writes)
        XCTAssertEqual(shown.count, 1)
        model.cardDidDisappear(row, in: .mailAgenda)
    }

    func testFailureStaysWithItsFileUntilTheNextTry() async {
        let model = makeModel(), event = meeting(), info = file("f1", "plan.pdf")
        model.cardDidAppear(event, in: .popover)
        await model.preview(info, of: event) { _, _, _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(model.failures["f1"]?.action, .preview)
        XCTAssertTrue(previewCopies().isEmpty)
        await model.preview(info, of: event, download: writes)
        XCTAssertNil(model.failures["f1"])
        XCTAssertEqual(shown.count, 1)
    }

    func testCancellationIsNoFailure() async {
        let model = makeModel(), event = meeting()
        model.cardDidAppear(event, in: .popover)
        await model.preview(file("f1", "plan.pdf"), of: event) { _, _, _ in throw CancellationError() }
        XCTAssertTrue(model.failures.isEmpty)
    }

    func testSaveFinishesWithoutItsCardAndTellsWhenItFailed() async {
        let model = makeModel(), event = meeting(), info = file("f1", "plan.pdf")
        let target = folder.appendingPathComponent("plan.pdf")
        await model.save(info, of: event, to: target, download: writes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(alerts.isEmpty)

        await model.save(info, of: event, to: target) { _, _, _ in throw URLError(.timedOut) }
        XCTAssertEqual(alerts, [["plan.pdf"]])

        model.cardDidAppear(event, in: .popover)
        await model.save(info, of: event, to: target) { _, _, _ in throw URLError(.timedOut) }
        XCTAssertEqual(alerts.count, 1, "said in the card instead")
        XCTAssertEqual(model.failures["f1"]?.action, .save)
    }

    func testSaveAllKeepsEveryFileAndSkipsMessages() async throws {
        let model = makeModel(), event = meeting()
        try Data("old".utf8).write(to: folder.appendingPathComponent("plan.pdf"))
        await model.saveAll(
            [file("f1", "plan.pdf"), file("f2", "plan.pdf"), file("f3", "RE: notes", message: true), file("f4", "README")],
            of: event, to: folder, download: writes
        )
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(saved, ["README", "plan 2.pdf", "plan 3.pdf", "plan.pdf"])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("plan.pdf")), Data("old".utf8))
    }

    func testSaveAllTakesAFileThatIsStillOnItsWayToAPreview() async {
        let model = makeModel(), event = meeting(), target = folder.appendingPathComponent("all", isDirectory: true)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        model.cardDidAppear(event, in: .popover)
        await model.preview(file("f1", "a.pdf"), of: event) { [writes] info, event, url in
            await model.saveAll([info, file("f2", "b.pdf")], of: event, to: target, download: writes)
            XCTAssertEqual(model.pending, ["f1"], "the preview is still on its way")
            try await writes(info, event, url)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted(), ["a.pdf", "b.pdf"])
        XCTAssertTrue(model.pending.isEmpty)
    }

    func testSaveAllTellsOnceAboutEveryFailure() async {
        let model = makeModel(), files = [file("f1", "a.pdf"), file("f2", "b.pdf"), file("f3", "c.pdf")]
        await model.saveAll(files, of: meeting(), to: folder) { info, _, url in
            if info.id != "f2" { throw URLError(.timedOut) }
            try Data().write(to: url)
        }
        XCTAssertEqual(alerts, [["a.pdf", "c.pdf"]])
    }

    func testRejectedPasswordStopsTheRest() async {
        let event = meeting(), files = [file("f1", "a.pdf"), file("f2", "b.pdf")]
        for error in [OWAError.authenticationFailed("no"), MailError.blocked("locked")] as [Error] {
            alerts = []
            var requests = 0
            let model = makeModel()
            await model.saveAll(files, of: event, to: folder) { _, _, _ in requests += 1; throw error }
            XCTAssertEqual(requests, 1)
            XCTAssertEqual(alerts, [["a.pdf", "b.pdf"]])
            model.cardDidAppear(event, in: .popover)
            await model.saveAll(files, of: event, to: folder) { _, _, _ in throw error }
            XCTAssertEqual(Set(model.failures.keys), ["f1", "f2"])
        }
    }

    func testCopySomebodyChangedOutlivesTheOthers() async throws {
        let files = FileManager.default, lifetime = MailAttachmentFiles.previewLifetime
        let untouched = try await MailAttachmentFiles.previewCopy(named: "a.xlsx", in: previews) { try Data("a".utf8).write(to: $0) }
        let changed = try await MailAttachmentFiles.previewCopy(named: "b.xlsx", in: previews) { try Data("b".utf8).write(to: $0) }
        XCTAssertFalse(files.isWritableFile(atPath: changed.path), "an app has to ask where to save")
        XCTAssertNotNil(try changed.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)

        let edit = Date().addingTimeInterval(600)
        try files.setAttributes([.modificationDate: edit], ofItemAtPath: changed.path)
        MailAttachmentFiles.clearStalePreviews(in: [previews], now: Date().addingTimeInterval(lifetime + 60))
        XCTAssertFalse(files.fileExists(atPath: untouched.path))
        XCTAssertTrue(files.fileExists(atPath: changed.path))
        MailAttachmentFiles.clearStalePreviews(in: [previews], lifetime: 0, now: Date().addingTimeInterval(1))
        XCTAssertTrue(files.fileExists(atPath: changed.path), "nor when the mail window closes")
        MailAttachmentFiles.clearStalePreviews(in: [previews], now: edit.addingTimeInterval(MailAttachmentFiles.editedPreviewLifetime + 60))
        XCTAssertFalse(files.fileExists(atPath: changed.path))
    }

    func testDisguisedNamesLoseTheirDisguise() {
        let names = [
            "Invoice\u{202E}fdp.app": "Invoicefdp.app",
            "a\u{2066}b\u{2069}\u{200E}.pdf": "ab.pdf",
            "re\u{200B}port\u{FEFF}.pdf": "report.pdf",
            "report.pdf\(String(repeating: " ", count: 60)).app": "report.pdf .app",
            "report.pdf\(String(repeating: "\u{2800}", count: 60)).app": "report.pdf .app",
            "a\r\nb\u{2028}c\u{0}d\t.txt ": "a b c d .txt",
            "\u{202E}": "",
        ]
        for (name, expected) in names { XCTAssertEqual(MailAttachmentInfo.readableName(name), expected) }
        for name in ["План 2026.xlsx", "דוח.pdf", "👩‍💻 ❤️.png", "می‌خواهم.docx", "🏴󠁧󠁢󠁥󠁮󠁧󠁿.txt"] {
            XCTAssertEqual(MailAttachmentInfo.readableName(name), name)
        }
        XCTAssertEqual(MailAttachmentFiles.safeFileName("\u{202E}../\u{200B}.ssh"), "_.ssh")
        XCTAssertEqual(MailAttachmentFiles.safeFileName("\u{200B}..\u{200B}"), "attachment")
    }

    func testNamesAreCleanedAsTheyArrive() {
        func name(_ raw: String) -> String? {
            OWAMailParsers.attachment(from: ["AttachmentId": ["Id": "A"], "Name": raw])?.name
        }
        XCTAssertEqual(name("Invoice\u{202E}fdp.app"), "Invoicefdp.app")
        XCTAssertEqual(name("\u{200B}"), "attachment")
    }

    func testStaleCopiesGoFreshOnesStay() throws {
        let files = FileManager.default
        let copy = previews.appendingPathComponent("copy", isDirectory: true)
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        MailAttachmentFiles.clearStalePreviews(in: [previews], now: Date().addingTimeInterval(60))
        XCTAssertTrue(files.fileExists(atPath: copy.path))
        MailAttachmentFiles.clearStalePreviews(in: [previews], now: Date().addingTimeInterval(MailAttachmentFiles.previewLifetime + 60))
        XCTAssertFalse(files.fileExists(atPath: copy.path))
    }

    func testAttachedMessageOpensItsMeetingInOWA() throws {
        let url = try XCTUnwrap(MailOWALink.url(serverURL: "mail.example.com", itemID: "AAMk+/=", item: .meeting))
        XCTAssertTrue(url.absoluteString.contains("ItemID=AAMk%2B%2F"))
        XCTAssertTrue(url.absoluteString.contains("viewmodel=ICalendarItemDetailsViewModelFactory"))
    }
}

/// The download goes through the meeting's own account, whatever mail is set to.
@MainActor
final class CalendarServiceAttachmentTests: XCTestCase {
    private let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: destination)
    }

    private func account(_ name: String) -> CalendarAccount {
        CalendarAccount(displayName: name, serverURL: "example.com", email: "\(name)@example.com")
    }

    private func makeService(_ providers: [AttachmentProvider]) -> CalendarService {
        let service = CalendarService(
            providers: providers,
            notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(),
            loadPersistedAccounts: false,
            startBackgroundTasks: false
        )
        service.replaceAccountsForTests(providers.map(\.account))
        return service
    }

    func testDownloadsFromTheAccountOfTheMeeting() async throws {
        let first = AttachmentProvider(account: account("a")), second = AttachmentProvider(account: account("b"))
        let service = makeService([first, second])
        try await service.saveAttachment(file("f1", "a.pdf"), of: meeting(accountID: second.account.id), to: destination)
        let calls = (await first.requested, await second.requested)
        XCTAssertEqual(calls.0, [])
        XCTAssertEqual(calls.1, ["f1"])
        XCTAssertEqual(try Data(contentsOf: destination), Data("f1".utf8))
    }

    func testAttachedMessageIsNotRequested() async {
        let provider = AttachmentProvider(account: account("a"))
        let service = makeService([provider])
        do {
            try await service.saveAttachment(file("f1", "RE: x", message: true), of: meeting(accountID: provider.account.id), to: destination)
            XCTFail("expected a refusal")
        } catch {}
        let requested = await provider.requested
        XCTAssertEqual(requested, [])
    }

    func testRejectedPasswordBlocksTheNextDownload() async {
        let provider = AttachmentProvider(account: account("a"), failure: OWAError.authenticationFailed("rejected"))
        let service = makeService([provider])
        for _ in 0..<2 {
            do {
                try await service.saveAttachment(file("f1", "a.pdf"), of: meeting(accountID: provider.account.id), to: destination)
                XCTFail("expected a failure")
            } catch {}
        }
        XCTAssertTrue(service.syncStatus.blocksSync)
        let requested = await provider.requested
        XCTAssertEqual(requested, ["f1"], "the second try never reaches the server")
    }
}

private actor AttachmentProvider: CalendarProvider, MailProvider {
    nonisolated let account: CalendarAccount
    private let failure: Error?
    private(set) var requested: [String] = []

    init(account: CalendarAccount, failure: Error? = nil) {
        self.account = account
        self.failure = failure
    }

    func mailAttachment(id: String, maxBytes: Int) async throws -> Data {
        requested.append(id)
        if let failure { throw failure }
        return Data(id.utf8)
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] { [] }
    func validateCredentials() async throws {}
    func mailFolders() async throws -> [MailFolder] { [] }
    func mailFolderCounts(_ folders: [MailFolderRef]) async throws -> [MailFolder] { [] }
    func mailConversations(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter) async throws -> MailConversationPage { throw MailError.notSupported }
    func mailItems(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter, count: Int) async throws -> MailItemPage { throw MailError.notSupported }
    func mailThread(conversationID: String, ignoringFolders: [String]) async throws -> MailThread { throw MailError.notFound }
    func mailMessage(_ ref: MailItemRef) async throws -> MailMessage { throw MailError.notFound }
    func mailUpdate(_ targets: [MailItemTarget], _ update: MailItemUpdate) async throws -> [MailItemRef] { [] }
    func mailMove(_ refs: [MailItemRef], to folder: MailFolderRef) async throws -> [MailItemRef] { [] }
    func mailSearch(_ query: MailSearchQuery, offset: Int, count: Int) async throws -> MailSearchPage { throw MailError.notSupported }
    func mailEndSearch() async {}
    func mailSend(_ outgoing: MailOutgoing) async throws -> MailItemRef? { nil }
    func mailDraftForReview(_ ref: MailItemRef) async throws -> MailMessage { throw MailError.notSupported }
    func mailSendDraft(_ ref: MailItemRef) async throws {}
    func mailDeleteDraft(_ ref: MailItemRef) async throws {}
}
