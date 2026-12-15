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
    /// Tells about a failed save when its card is gone: the user picked a place for the file
    /// and would otherwise look for it there.
    private let reportSaveFailure: @MainActor (_ name: String, _ message: String) -> Void

    init(
        previewDirectory: URL = MailAttachmentFiles.meetingPreviewDirectory,
        isPopoverVisible: @escaping @MainActor () -> Bool = { PostJoinDismissController.shared.registeredPopoverWindow?.isVisible == true },
        showPreview: @escaping @MainActor (URL) -> Void = { MailQuickLook.shared.show($0) },
        reportSaveFailure: @escaping @MainActor (String, String) -> Void = { name, message in
            let alert = NSAlert()
            alert.messageText = LocalizationService().tr("meeting.attachments.saveFailed", name)
            alert.informativeText = message
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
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
        guard begin(attachment) else { return }
        defer { pending.remove(attachment.id) }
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
        guard begin(attachment) else { return }
        defer { pending.remove(attachment.id) }
        do {
            try await download(attachment, event, destination)
            MailAttachmentFiles.markQuarantined(destination)
        } catch {
            guard !MailCancellation.isCancellation(error) else { return }
            if isShown(event) {
                note(error, for: attachment, of: event, action: .save)
            } else {
                reportSaveFailure(attachment.name, error.localizedDescription)
            }
        }
    }

    /// Downloads every file into `folder`, one after another, next to whatever is there.
    func saveAll(_ attachments: [MailAttachmentInfo], of event: CalendarEvent, to folder: URL, download: @escaping Download) async {
        for attachment in attachments where !attachment.isItemAttachment {
            await save(attachment, of: event, to: MailAttachmentFiles.freeURL(for: attachment.name, in: folder), download: download)
        }
    }

    private func begin(_ attachment: MailAttachmentInfo) -> Bool {
        guard !attachment.isItemAttachment, pending.insert(attachment.id).inserted else { return false }
        failures[attachment.id] = nil
        return true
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
            self = Self.files(of: details.attachments)
        case .idle, .loading:
            self = event.detailedAttachments.map(Self.files) ?? (event.hasAttachments ? .loading : .hidden)
        case .failed:
            self = event.detailedAttachments.map(Self.files) ?? (event.hasAttachments ? .failed : .hidden)
        }
    }

    private static func files(of attachments: [MailAttachmentInfo]?) -> Self {
        let files = (attachments ?? []).filter { !$0.isInline }
        return files.isEmpty ? .hidden : .files(files)
    }

    static func visible(_ files: [MailAttachmentInfo], expanded: Bool) -> [MailAttachmentInfo] {
        expanded || files.count <= foldLimit ? files : Array(files.prefix(foldedCount))
    }
}
