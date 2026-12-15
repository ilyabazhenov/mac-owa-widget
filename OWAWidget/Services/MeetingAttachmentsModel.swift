import AppKit
import SwiftUI

/// Opens and saves files attached to meetings. One for the app rather than one per card: a
/// preview or a save panel takes focus from the popover, which closes with its card, and the
/// download has to go on without them.
@MainActor
final class MeetingAttachmentsModel: ObservableObject {
    typealias Download = @MainActor (_ attachment: MailAttachmentInfo, _ event: CalendarEvent, _ destination: URL) async throws -> Void

    static let shared = MeetingAttachmentsModel()

    /// What went wrong, and what "Try Again" repeats.
    struct Failure: Equatable {
        enum Action { case preview, save }
        let action: Action
        let message: String
        let eventID: String
    }

    /// Attachments being downloaded, by id.
    @Published private(set) var pending: Set<String> = []
    /// Downloads under way for each of them: a file may go into a preview and a folder at once.
    private var downloads: [String: Int] = [:]
    /// What went wrong with an attachment, shown under its row until the next try.
    @Published private(set) var failures: [String: Failure] = [:]
    /// Where a meeting shows its files. The popover and the mail window can be open at once,
    /// each with a meeting of its own.
    enum Place { case popover, mailAgenda }
    /// The meeting on screen in each place, by event id.
    private var shownEventIDs: [Place: String] = [:]

    private let previewDirectory: URL
    private let isPopoverVisible: @MainActor () -> Bool
    private let showPreview: @MainActor (URL) -> Void
    /// Tells about files that were not saved when their card is gone: the user picked a place
    /// for them and would otherwise look there.
    private let reportSaveFailure: @MainActor (_ names: [String], _ message: String) -> Void

    init(
        previewDirectory: URL = MailAttachmentFiles.meetingPreviewDirectory,
        isPopoverVisible: @escaping @MainActor () -> Bool = { PostJoinDismissController.shared.registeredPopoverWindow?.isVisible == true },
        showPreview: @escaping @MainActor (URL) -> Void = { MailQuickLook.shared.show($0) },
        reportSaveFailure: @escaping @MainActor ([String], String) -> Void = { names, message in
            let localization = LocalizationService()
            let alert = NSAlert()
            if names.count == 1 {
                alert.messageText = localization.tr("meeting.attachments.saveFailed", names[0])
                alert.informativeText = message
            } else {
                alert.messageText = localization.tr("meeting.attachments.saveFailedSeveral", names.count)
                alert.informativeText = names.joined(separator: "\n") + "\n\n" + message
            }
            NSApp.activate(ignoringOtherApps: true)
            PopoverCompanion.runModal(alert)
        }
    ) {
        self.previewDirectory = previewDirectory
        self.isPopoverVisible = isPopoverVisible
        self.showPreview = showPreview
        self.reportSaveFailure = reportSaveFailure
    }

    func cardDidAppear(_ event: CalendarEvent, in place: Place) {
        shownEventIDs[place] = event.id
    }

    func cardDidDisappear(_ event: CalendarEvent, in place: Place) {
        // Another meeting's card may already be up: its appearance can come first.
        if shownEventIDs[place] == event.id { shownEventIDs[place] = nil }
        failures = failures.filter { $0.value.eventID != event.id }
    }

    /// Downloads a copy and opens it in Quick Look, unless its card closed meanwhile: a window
    /// out of nowhere is worse than one more click.
    func preview(_ attachment: MailAttachmentInfo, of event: CalendarEvent, download: @escaping Download) async {
        // A second click while the file is on its way starts nothing.
        guard !attachment.isItemAttachment, !pending.contains(attachment.id) else { return }
        begin(attachment)
        defer { end(attachment) }
        do {
            let file = try await MailAttachmentFiles.previewCopy(named: attachment.name, in: previewDirectory) {
                try await download(attachment, event, $0)
            }
            guard isShown(event) else {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                return
            }
            showPreview(file)
        } catch {
            // With the card gone nobody waits for the preview any more.
            if isShown(event) { note(error, for: attachment, of: event, action: .preview) }
        }
    }

    /// Downloads the file into `destination`, replacing a file there: the save panel asked.
    func save(_ attachment: MailAttachmentInfo, of event: CalendarEvent, to destination: URL, download: @escaping Download) async {
        await save([attachment], of: event, download: download) { _ in destination }
    }

    /// Downloads every file into `folder`, one after another, next to whatever is there.
    func saveAll(_ attachments: [MailAttachmentInfo], of event: CalendarEvent, to folder: URL, download: @escaping Download) async {
        await save(attachments, of: event, download: download) { MailAttachmentFiles.freeURL(for: $0.name, in: folder) }
    }

    /// Never skips a file that is on its way somewhere else, say into a preview: the user was
    /// promised a file in this very place.
    private func save(
        _ attachments: [MailAttachmentInfo], of event: CalendarEvent, download: Download, to destination: (MailAttachmentInfo) -> URL
    ) async {
        let files = attachments.filter { !$0.isItemAttachment }
        var failed: [(file: MailAttachmentInfo, error: Error)] = []
        for (index, file) in files.enumerated() {
            begin(file)
            defer { end(file) }
            do {
                let url = destination(file)
                try await download(file, event, url)
                MailAttachmentFiles.markQuarantined(url)
            } catch {
                if MailCancellation.isCancellation(error) { break }
                // A rejected password fails the rest as well, and every try counts towards the
                // lockout of the domain account.
                let stops = Self.stopsFurtherRequests(error)
                let lost = stops ? Array(files[index...]) : [file]
                failed += lost.map { ($0, error) }
                if isShown(event) { lost.forEach { note(error, for: $0, of: event, action: .save) } }
                if stops { break }
            }
        }
        guard let first = failed.first else { return }
        if isShown(event) {
            // The card may have been closed and opened again since.
            for (file, error) in failed { note(error, for: file, of: event, action: .save) }
        } else {
            // One window for all of them.
            reportSaveFailure(failed.map(\.file.name), first.error.localizedDescription)
        }
    }

    private static func stopsFurtherRequests(_ error: Error) -> Bool {
        if case MailError.blocked = error { return true }
        return OWAError.isAuthError(error)
    }

    private func begin(_ attachment: MailAttachmentInfo) {
        downloads[attachment.id, default: 0] += 1
        pending.insert(attachment.id)
        failures[attachment.id] = nil
    }

    private func end(_ attachment: MailAttachmentInfo) {
        downloads[attachment.id, default: 1] -= 1
        guard downloads[attachment.id] ?? 0 <= 0 else { return }
        downloads[attachment.id] = nil
        pending.remove(attachment.id)
    }

    private func note(_ error: Error, for attachment: MailAttachmentInfo, of event: CalendarEvent, action: Failure.Action) {
        guard !MailCancellation.isCancellation(error) else { return }
        failures[attachment.id] = Failure(action: action, message: error.localizedDescription, eventID: event.id)
    }

    private func isShown(_ event: CalendarEvent) -> Bool {
        shownEventIDs[.mailAgenda] == event.id || (shownEventIDs[.popover] == event.id && isPopoverVisible())
    }
}

/// What the card shows about a meeting's files, kept pure for tests.
enum MeetingAttachmentsSection: Equatable {
    case hidden, loading, failed
    case files([MailAttachmentInfo])

    /// More than this fold behind "N more", so the agenda stays in sight.
    static let foldLimit = 4
    static let foldedCount = 3

    /// A meeting Exchange did not flag shows nothing while it loads: most have no files, and a
    /// line that comes and goes would flicker in every card.
    init(state: MeetingDetailContentView.DetailsLoadState, event: CalendarEvent) {
        switch state {
        case .loaded(let details):
            // No list although Exchange flagged the meeting: better said than shown as no files.
            self = (details.attachments ?? event.detailedAttachments).map(Self.withoutPictures) ?? (event.hasAttachments ? .failed : .hidden)
        case .idle, .loading:
            self = event.detailedAttachments.map(Self.withoutPictures) ?? (event.hasAttachments ? .loading : .hidden)
        case .failed:
            self = event.detailedAttachments.map(Self.withoutPictures) ?? (event.hasAttachments ? .failed : .hidden)
        }
    }

    private static func withoutPictures(_ attachments: [MailAttachmentInfo]) -> Self {
        let files = attachments.filter { !$0.isInline }
        return files.isEmpty ? .hidden : .files(files)
    }

    static func visible(_ files: [MailAttachmentInfo], expanded: Bool) -> [MailAttachmentInfo] {
        expanded || files.count <= foldLimit ? files : Array(files.prefix(foldedCount))
    }
}
