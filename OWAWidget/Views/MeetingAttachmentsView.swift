import AppKit
import SwiftUI

/// The files attached to a meeting, in its card (design: `docs/mockups/meeting-attachments.html`).
/// A click opens Quick Look rather than the file's own app: somebody else sent it.
struct MeetingAttachmentsView: View {
    let event: CalendarEvent
    /// Owned by `MeetingDetailContentView`: files, attendees and the agenda share one request.
    let state: MeetingDetailContentView.DetailsLoadState
    /// The narrow agenda column: the files alone, without the titled line over them.
    var isCompact = false
    let onRetry: () -> Void

    @EnvironmentObject private var localization: LocalizationService
    @EnvironmentObject private var calendarService: CalendarService
    @ObservedObject private var model = MeetingAttachmentsModel.shared
    @State private var isExpanded = false

    var body: some View {
        Group {
            switch MeetingAttachmentsSection(state: state, event: event) {
            case .hidden:
                EmptyView()
            case .loading:
                header {
                    ProgressView().controlSize(.mini)
                    Text(localization.tr("meeting.attachments.loading"))
                }
            case .failed:
                header {
                    Text(localization.tr("meeting.attachments.failed"))
                    retryButton(onRetry)
                }
            case .files(let files):
                list(files)
            }
        }
        .onChange(of: event.id) { _ in isExpanded = false }
    }

    private func list(_ files: [MailAttachmentInfo]) -> some View {
        let visible = MeetingAttachmentsSection.visible(files, expanded: isExpanded)
        return VStack(alignment: .leading, spacing: 2) {
            if !isCompact {
                header {
                    Text(localization.tr("meeting.attachments.title")).fontWeight(.medium)
                    Text("\(files.count)").foregroundStyle(.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                ForEach(visible) { file in
                    MeetingAttachmentRow(
                        attachment: file,
                        isPending: model.pending.contains(file.id),
                        isCompact: isCompact,
                        failure: model.failures[file.id],
                        owaURL: file.isItemAttachment ? owaURL : nil,
                        onPreview: { preview(file) },
                        onSave: { save(file) },
                        onSaveAll: files.filter { !$0.isItemAttachment }.count > 1 ? { saveAll(files) } : nil
                    )
                }
                if visible.count < files.count {
                    Button(localization.tr("meeting.attachments.more", files.count - visible.count)) { isExpanded = true }
                        .buttonStyle(.plain)
                        .font(.app(.footnote))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
            }
            // The files' icons line up with the text of the rows above.
            .padding(.leading, isCompact ? 0 : 16)
        }
    }

    private func header<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "paperclip").frame(width: 16)
            content()
        }
        .font(.app(.body))
        .foregroundStyle(.secondary)
    }

    private func retryButton(_ action: @escaping () -> Void) -> some View {
        Button(localization.tr("mail.retry"), action: action)
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
    }

    /// The meeting itself in OWA: an attached message has no address of its own.
    private var owaURL: URL? {
        calendarService.accounts.first { $0.id == event.accountID }
            .flatMap { MailOWALink.url(serverURL: $0.serverURL, itemID: event.id, item: .meeting) }
    }

    // MARK: - Actions

    private var download: MeetingAttachmentsModel.Download {
        { [calendarService] attachment, event, destination in
            try await calendarService.saveAttachment(attachment, of: event, to: destination)
        }
    }

    private func preview(_ file: MailAttachmentInfo) {
        Task { await model.preview(file, of: event, download: download) }
    }

    private func save(_ file: MailAttachmentInfo) {
        Task {
            guard let url = MailAttachmentFiles.askDestination(for: file.name) else { return }
            await model.save(file, of: event, to: url, download: download)
        }
    }

    private func saveAll(_ files: [MailAttachmentInfo]) {
        Task {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            guard PopoverCompanion.runModal(panel) == .OK, let folder = panel.url else { return }
            await model.saveAll(files, of: event, to: folder, download: download)
        }
    }
}

/// The files of a meeting unfolded in the mail window's agenda. The agenda has no other use for
/// the details, so they load here, and only for a meeting that has files.
struct MeetingAgendaAttachmentsView: View {
    let event: CalendarEvent

    @EnvironmentObject private var calendarService: CalendarService
    @State private var state: MeetingDetailContentView.DetailsLoadState = .idle
    @State private var attempt = 0

    /// An edited meeting may have other files.
    private struct Request: Equatable {
        let changeKey: String?
        let attempt: Int
    }

    var body: some View {
        MeetingAttachmentsView(event: event, state: state, isCompact: true) { attempt += 1 }
            .task(id: Request(changeKey: event.changeKey, attempt: attempt)) {
                // The files on screen stay until the new list is here.
                if case .loaded = state {} else { state = .loading }
                do {
                    let details = try await calendarService.loadDetails(for: event)
                    guard !Task.isCancelled else { return }
                    state = .loaded(details)
                } catch {
                    guard !Task.isCancelled else { return }
                    state = .failed
                }
            }
            .onAppear { MeetingAttachmentsModel.shared.cardDidAppear(event, in: .mailAgenda) }
            .onDisappear { MeetingAttachmentsModel.shared.cardDidDisappear(event, in: .mailAgenda) }
    }
}

private struct MeetingAttachmentRow: View {
    let attachment: MailAttachmentInfo
    let isPending: Bool
    /// A narrow column: the name takes two lines, and the preview button goes, since a click on
    /// the row does the same. Files of one meeting often share the start and end of their names.
    let isCompact: Bool
    let failure: MeetingAttachmentsModel.Failure?
    /// Where an attached message opens; `nil` for files.
    let owaURL: URL?
    let onPreview: () -> Void
    let onSave: () -> Void
    /// `nil` when the meeting has a single file.
    let onSaveAll: (() -> Void)?

    @EnvironmentObject private var localization: LocalizationService
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                Button(action: primaryAction) {
                    HStack(spacing: 7) {
                        Image(systemName: attachment.isItemAttachment ? "envelope" : "doc")
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(attachment.name)
                            .lineLimit(isCompact ? 2 : 1)
                            // The middle goes, so the extension stays in sight.
                            .truncationMode(.middle)
                        Text(MailPresentation.byteCount(attachment.size))
                            .font(.app(.caption))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(attachment.name)
                .accessibilityLabel("\(attachment.name), \(MailPresentation.byteCount(attachment.size))")
                .accessibilityHint(localization.tr(attachment.isItemAttachment ? "mail.action.openInOWA" : "mail.attachment.preview"))
                trailing
            }
            .font(.app(isCompact ? .footnote : .body))
            .padding(.horizontal, 6)
            .padding(.vertical, isCompact ? 2 : 0)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(MailHover.fill(hovered: isHovering, pressed: false)))
            .onHover { isHovering = $0 }
            // A popover closed under the pointer sends no hover exit.
            .onReceive(NotificationCenter.default.publisher(for: .owaPopoverDidOpen)) { _ in isHovering = false }
            .contextMenu { menu }

            if let failure {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(failure.message).fixedSize(horizontal: false, vertical: true)
                    Button(localization.tr("mail.retry"), action: failure.action == .save ? onSave : onPreview)
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
                .font(.app(.footnote))
                .foregroundStyle(.secondary)
                .padding(.leading, 27)
                .padding(.bottom, 3)
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if isPending {
            ProgressView()
                .controlSize(.small)
                .frame(width: isCompact ? 24 : 48)
                .help(localization.tr("mail.attachment.downloading"))
        } else if attachment.isItemAttachment {
            if owaURL != nil {
                button("arrow.up.forward.square", "mail.action.openInOWA", action: primaryAction)
            }
        } else {
            // Faded rather than removed, so the name keeps its width under the pointer, and
            // VoiceOver reaches the buttons without hovering.
            HStack(spacing: 2) {
                if !isCompact { button("eye", "mail.attachment.preview", action: onPreview) }
                button("arrow.down.circle", "mail.attachment.save", action: onSave)
            }
            .opacity(isHovering ? 1 : 0)
        }
    }

    private func button(_ icon: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(.mailIcon)
            .foregroundStyle(.secondary)
            .help(localization.tr(key))
            .accessibilityLabel(localization.tr(key))
    }

    @ViewBuilder
    private var menu: some View {
        if attachment.isItemAttachment {
            if owaURL != nil { Button(localization.tr("mail.action.openInOWA"), action: primaryAction) }
        } else {
            Button(localization.tr("mail.attachment.preview"), action: onPreview).disabled(isPending)
            Button(localization.tr("mail.attachment.save"), action: onSave).disabled(isPending)
        }
        if let onSaveAll {
            Divider()
            Button(localization.tr("meeting.attachments.saveAll"), action: onSaveAll)
        }
    }

    private func primaryAction() {
        guard attachment.isItemAttachment else { return onPreview() }
        guard let owaURL else { return }
        NSWorkspace.shared.open(owaURL)
        PostJoinDismissController.shared.dismissAfterJoin(context: .detailPanel)
    }
}
