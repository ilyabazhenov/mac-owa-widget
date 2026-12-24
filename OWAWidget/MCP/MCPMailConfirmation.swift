import AppKit
import SwiftUI

@MainActor
final class MCPMailFormatSelection: ObservableObject, Equatable {
    nonisolated static func == (lhs: MCPMailFormatSelection, rhs: MCPMailFormatSelection) -> Bool { lhs === rhs }
    @Published var value: MailBodyFormat
    @Published var revision: MailBodyRevision?
    @Published private(set) var editingSince: Date?
    private var paused: TimeInterval = 0

    func beginEditing() {
        guard editingSince == nil else { return }
        editingSince = Date()
    }

    func pausedTime(at date: Date = Date()) -> TimeInterval {
        paused + (editingSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    func finishEditing(_ edit: MailBodyRevision?) {
        guard editingSince != nil else { return }
        paused = pausedTime()
        editingSince = nil
        if let edit { revision = edit }
    }

    init(_ value: MailBodyFormat) { self.value = value }
}

/// An email an MCP client asked to send, exactly as it would go out.
struct MCPMailProposal: Equatable, Sendable {
    struct Recipient: Equatable, Sendable {
        let email: String
        let isExternal: Bool
        /// Not among the original message's sender and recipients: the assistant added it.
        let isNew: Bool
    }

    struct Original: Equatable, Sendable {
        let from: String
        let subject: String
        let received: Date?
    }

    let kind: MailOutgoing.Kind
    let to: [Recipient]
    let cc: [Recipient]
    /// What the recipients see as the subject (the server's RE:/FW: form when left to it).
    let subject: String
    let body: String
    let original: Original?
    /// Names of the attachments a forward carries along.
    let forwardedAttachments: [String]
    /// Files the assistant attaches: these bytes are uploaded after Send.
    var attachments: [MCPOutgoingAttachment] = []
    let client: String
    let externalCheckAvailable: Bool
    /// The app's compose window is available (mail turned on), so the email can be handed to it.
    var canOpenDraft = true
    var formattedBody: MCPMailHTML? = nil
    var formatChoice: MCPMailFormatSelection?
    var hasInlineImages = false

    var recipients: [Recipient] { to + cc }
    var hasDiskFiles: Bool { attachments.contains(where: \.isFromDisk) }
    var attachmentBytes: Int { attachments.reduce(0) { $0 + $1.file.data.count } }
    /// Seconds before Send works: longer when a file from the Mac goes along.
    var sendDelaySeconds: Int { hasDiskFiles ? 5 : 3 }
    var hasExternalRecipients: Bool { recipients.contains(where: \.isExternal) }
    var hasNewRecipients: Bool { kind != .new && recipients.contains(where: \.isNew) }
    var hasHiddenCharacters: Bool { [subject, body].contains(where: MCPMeetingTextPolicy.containsHiddenCharacters) }
}

@MainActor
protocol MCPMailConfirming: AnyObject {
    func confirm(_ proposal: MCPMailProposal, timeout: TimeInterval) async -> MCPConfirmationOutcome
}

@MainActor
protocol MCPMailConfirmationPresenting: AnyObject {
    func show(
        _ proposal: MCPMailProposal,
        deadline: Date,
        onConfirm: @escaping () -> Void,
        onReject: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        onPreview: @escaping () -> Void
    )
    func close()
}

/// The prepare_mail question, over ``MCPConfirmationWaiter``: exactly one answer per request — a
/// button, the timeout or the client's cancellation — and a click on a replaced panel answers nothing.
@MainActor
final class MCPMailConfirmationController: MCPMailConfirming {
    private let presenter: MCPMailConfirmationPresenting
    private let waiter = MCPConfirmationWaiter(logName: "prepare_mail")
    /// The user opened one of the files: running out of time then hands the email to the
    /// compose window rather than dropping it, since the user was plainly working on it.
    private var previewed = false

    init(presenter: MCPMailConfirmationPresenting? = nil) {
        self.presenter = presenter ?? MCPMailConfirmationPanel()
    }

    func confirm(_ proposal: MCPMailProposal, timeout: TimeInterval) async -> MCPConfirmationOutcome {
        let presenter = presenter
        previewed = false
        return await waiter.wait(
            timeout: timeout,
            pausedTime: { proposal.formatChoice?.pausedTime() ?? 0 },
            timeoutOutcome: { [weak self] in
                (self?.previewed == true && proposal.canOpenDraft) ? .handedOff : .timedOut
            },
            show: { [weak self] deadline, answer in
                presenter.show(
                    proposal,
                    deadline: deadline,
                    onConfirm: { answer(.confirmed) },
                    onReject: { answer(.rejected) },
                    onEdit: { answer(.handedOff) },
                    onPreview: { [weak self] in self?.previewed = true }
                )
            },
            close: { presenter.close() }
        )
    }
}

@MainActor
final class MCPMailConfirmationPanel: MCPMailConfirmationPresenting {
    private var panel: NSPanel?

    func show(
        _ proposal: MCPMailProposal,
        deadline: Date,
        onConfirm: @escaping () -> Void,
        onReject: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        onPreview: @escaping () -> Void
    ) {
        close()
        let localization = LocalizationService()
        let preview = previewWindow
        let screen = NotificationScreenPolicy.current.resolve()?.visibleFrame.size ?? CGSize(width: 1024, height: 768)
        let size = MCPMailConfirmationView.limits(for: proposal, screen: screen)
        let view = MCPMailConfirmationView(
            limits: size,
            formatChoice: proposal.formatChoice ?? MCPMailFormatSelection(.html),
            expandedWidth: min(940, screen.width - 32),
            resize: { [weak self] requested in
                guard let panel = self?.panel else { return }
                let frame = panel.frame
                let height = ceil(requested.height)
                let width = ceil(requested.width)
                guard abs(frame.height - height) > 1 || abs(frame.width - width) > 1 else { return }
                let rect = NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2,
                                  width: width, height: height)
                panel.setFrame(panel.constrainFrameRect(rect, to: panel.screen), display: true)
            },
            proposal: proposal,
            shownAt: Date(),
            deadline: deadline,
            localization: localization,
            onConfirm: onConfirm,
            onReject: onReject,
            onEdit: onEdit,
            onPreview: { [weak self] attachment in
                onPreview()
                preview.show(attachment, above: self?.panel)
            }
        )
        .environment(\.locale, localization.locale)
        // Hidden from screen sharing: the panel shows the whole letter. A click while it is not
        // key only brings it forward: "Send" is never pressed by the click that refocuses it.
        self.panel = MCPFloatingPanel.present(view, width: size.width, hiddenFromScreenSharing: true, firstClickActs: false)
    }

    func close() {
        previewWindow.close()
        panel?.close()
        panel = nil
    }

    private let previewWindow = MCPAttachmentPreviewWindow()
}

/// The Exchange draft is never sent while editing. Applying edits returns to review;
/// opening a separate draft hands the latest revision to the compose window.
struct MCPMailConfirmationView: View {
    static let visibleRecipientLimit = 8

    let limits: CGSize
    @ObservedObject var formatChoice: MCPMailFormatSelection
    let expandedWidth: CGFloat
    let resize: (CGSize) -> Void
    @State private var expanded = false
    private var editing: Bool { formatChoice.editingSince != nil }
    private var showsWideBody: Bool {
        expanded || editing || formatChoice.revision?.formatted?.fragment.contains("<table") == true
    }
    private var reviewedText: String { formatChoice.revision?.text ?? proposal.body }
    private var reviewedHTML: MCPMailHTML? {
        if let edited = formatChoice.revision { return edited.formatted }
        return proposal.formattedBody
    }
    let proposal: MCPMailProposal
    let shownAt: Date
    let deadline: Date
    let localization: LocalizationService
    let onConfirm: () -> Void
    let onReject: () -> Void
    let onEdit: () -> Void
    var onPreview: (MCPOutgoingAttachment) -> Void = { _ in }

    @State private var armed = false
    @State private var bodyHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    static func limits(for proposal: MCPMailProposal, screen: CGSize) -> CGSize {
        let table = proposal.formattedBody?.fragment.contains("<table") == true
        let width: CGFloat = table ? 800 : (proposal.body.count > 500 ? 600 : 440)
        return CGSize(width: min(width, screen.width - 32), height: min(850, screen.height - 32))
    }

    @State private var filesHeight: CGFloat = 0
    private var filesBoxHeight: CGFloat { min(ceil(filesHeight), limits.height * 0.4) }
    private var bodyBoxHeight: CGFloat { max(60, limits.height - 330 - filesBoxHeight) }

    static func lineCount(_ text: String) -> Int {
        text.isEmpty ? 0 : text.split(separator: "\n", omittingEmptySubsequences: false).count
    }
    /// Seconds left before "Send" works. Every email waits: the pause is there to make the
    /// recipients and text get read, not to judge which email is risky.
    @State private var sendCountdown = Self.sendDelaySeconds

    static let sendDelaySeconds = 3
    private var sendDelay: Int { proposal.sendDelaySeconds }

    /// "Send · 3" while counting down, "Send" once it can be pressed.
    static func sendLabel(remaining: Int, localization: LocalizationService) -> String {
        remaining > 0 ? localization.tr("mcp.mail.confirm.sendIn", remaining) : localization.tr("mcp.mail.confirm.send")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    MCPPanelBrandBar(localization: localization) {
                        Button { expanded.toggle() } label: {
                            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }.buttonStyle(.borderless).help(localization.tr("mail.visual.expand"))
                    }
                    title
                    VStack(alignment: .leading, spacing: 3) {
                        Text(proposal.subject.isEmpty ? localization.tr("mail.noSubject") : proposal.subject)
                            .font(.app(.title, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let original = proposal.original {
                            Text(localization.tr("mcp.mail.confirm.original", original.from, MailConfirmationText.date(original.received, localization: localization)))
                                .font(.app(.body))
                                .foregroundStyle(.secondary)
                        }
                    }
                    recipients
                    if proposal.hasHiddenCharacters {
                        note(localization.tr("mcp.confirm.hiddenCharacters"), icon: "eye.trianglebadge.exclamationmark", color: .orange)
                    }
                    if editing {
                        MailVisualEditor(localization: localization, format: formatChoice.value,
                                         formatted: reviewedHTML, text: reviewedText) { edit in
                            formatChoice.finishEditing(edit)
                        }
                        .frame(height: max(240, bodyBoxHeight))
                    } else {
                        reviewBody
                    }
                    if proposal.original != nil {
                        note(localization.tr("mcp.mail.confirm.quoted"), icon: "text.quote")
                    }
                }
                .padding(16)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: MailContentHeightKey.self, value: proxy.size.height)
                })
            }
            .frame(height: min(limits.height - 100 - filesBoxHeight, max(160, ceil(contentHeight))))
            .onPreferenceChange(MailContentHeightKey.self) { contentHeight = $0 }

            if filesHeight > 0 { Divider() }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    pendingFiles
                    if !proposal.forwardedAttachments.isEmpty {
                        note(localization.tr("mcp.mail.confirm.attachments", proposal.forwardedAttachments.count,
                                             proposal.forwardedAttachments.joined(separator: ", ")),
                             icon: "paperclip", color: .orange)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, proposal.attachments.isEmpty && proposal.forwardedAttachments.isEmpty ? 0 : 8)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: MailFilesHeightKey.self, value: proxy.size.height)
                })
            }
            .frame(height: max(1, filesBoxHeight))
            .onPreferenceChange(MailFilesHeightKey.self) { filesHeight = $0 }
            if filesHeight > filesBoxHeight + 1 {
                Label(localization.tr("mail.files.scroll"), systemImage: "arrow.down.circle")
                    .foregroundStyle(.orange).font(.app(.caption)).padding(.horizontal, 16)
            }

            TimelineView(.animation(minimumInterval: 0.25)) { context in
                let remaining = max(0, deadline.timeIntervalSince(context.date) + formatChoice.pausedTime(at: context.date))
                let total = max(1, deadline.timeIntervalSince(shownAt))
                GeometryReader { geometry in
                    Rectangle()
                        .fill((remaining <= 10 ? Color.orange : Color.secondary).opacity(0.7))
                        .frame(width: geometry.size.width * max(0, min(1, remaining / total)))
                }
                .frame(height: 2)
                .background(Color.primary.opacity(0.08))
            }
            if !editing { footer }
        }
        .frame(width: showsWideBody ? expandedWidth : limits.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onChange(of: proxy.size) { resize($0) }
        })
        .background(WindowDragArea())
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke((proposal.hasExternalRecipients ? Color.orange : Color.accentColor).opacity(0.4), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .task(id: shownAt) {
            armed = false
            let delay = sendDelay
            sendCountdown = delay
            let start = ContinuousClock.now
            try? await Task.sleep(for: MCPClientApprovalView.armingDelay)
            guard !Task.isCancelled else { return }
            armed = true
            for remaining in stride(from: delay - 1, through: 0, by: -1) {
                try? await Task.sleep(until: start + .seconds(delay - remaining), clock: .continuous)
                guard !Task.isCancelled else { return }
                sendCountdown = remaining
            }
        }
    }

    private var reviewBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(localization.tr("mcp.mail.confirm.body"))
                    .font(.app(.footnote, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                MailFormatPicker(format: $formatChoice.value, localization: localization)
                    .disabled(!armed || proposal.hasInlineImages)
                    .help(proposal.hasInlineImages ? localization.tr("mail.format.images") : "")
            }
            ScrollView {
                Group {
                    if formatChoice.value == .html, let formatted = reviewedHTML {
                        MailHTMLPreview(bodyHTML: formatted)
                    } else {
                        Text(verbatim: reviewedText.isEmpty ? " " : reviewedText)
                            .font(.app(.body))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: MailBodyHeightKey.self, value: proxy.size.height)
                    })
            }
            .frame(height: min(bodyBoxHeight, max(40, ceil(bodyHeight))))
            .scrollIndicators(.visible)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            .onPreferenceChange(MailBodyHeightKey.self) { bodyHeight = $0 }
            // How much text there is, and a plain warning when it runs past the box: the
            // user approves all of it, not the part in view. Characters are counted as
            // scalars, so anything that draws nothing still adds to the count.
            HStack(spacing: 6) {
                Text(localization.tr("mcp.mail.confirm.size", Self.lineCount(reviewedText), reviewedText.unicodeScalars.count))
                if bodyHeight > bodyBoxHeight + 1 {
                    Label(localization.tr("mcp.mail.confirm.scroll"), systemImage: "arrow.down.circle")
                        .foregroundStyle(.orange)
                }
            }
            .font(.app(.caption))
            .foregroundStyle(.secondary)
        }
    }

    private var kindKey: String {
        switch proposal.kind {
        case .new: "mcp.mail.confirm.title.new"
        case .reply: "mcp.mail.confirm.title.reply"
        case .replyAll: "mcp.mail.confirm.title.replyAll"
        case .forward: "mcp.mail.confirm.title.forward"
        }
    }

    private var title: some View {
        HStack(spacing: 8) {
            Image(systemName: proposal.kind == .forward ? "arrowshape.turn.up.right" : "paperplane")
                .font(.app(.title))
                .foregroundStyle(proposal.hasExternalRecipients ? Color.orange : Color.accentColor)
            Text(localization.tr(kindKey, proposal.client.isEmpty ? localization.tr("mcp.mail.confirm.unknownClient") : proposal.client))
                .font(.app(.body, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            TimelineView(.animation(minimumInterval: 0.25)) { context in
                let remaining = max(0, deadline.timeIntervalSince(context.date) + formatChoice.pausedTime(at: context.date))
                Text(localization.tr("mcp.confirm.countdown", Int(remaining.rounded(.up))))
                    .font(.app(.footnote).monospacedDigit())
                    .foregroundStyle(remaining <= 10 ? .orange : .secondary)
            }
            .fixedSize()
        }
    }

    private var recipients: some View {
        VStack(alignment: .leading, spacing: 4) {
            section(localization.tr("mcp.mail.confirm.to"), proposal.to)
            section(localization.tr("mcp.mail.confirm.cc"), proposal.cc)
            if !proposal.externalCheckAvailable {
                note(localization.tr("mcp.confirm.externalUnknown"), icon: "questionmark.diamond.fill", color: .orange)
            } else if proposal.hasExternalRecipients {
                note(localization.tr("mcp.mail.confirm.external"), icon: "exclamationmark.triangle.fill", color: .orange)
            }
            if proposal.hasNewRecipients {
                note(localization.tr("mcp.mail.confirm.newRecipients"), icon: "person.crop.circle.badge.plus", color: .orange)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ people: [MCPMailProposal.Recipient]) -> some View {
        if !people.isEmpty {
            Text(title).font(.app(.footnote, weight: .medium)).foregroundStyle(.secondary)
            // External and new addresses always, then the rest up to the limit. Without the
            // external check nothing can be told apart, so every address is listed.
            let flagged = people.filter { $0.isExternal || $0.isNew }
            let rest = people.filter { !$0.isExternal && !$0.isNew }
            let visible = proposal.externalCheckAvailable ? flagged + rest.prefix(max(0, Self.visibleRecipientLimit - flagged.count)) : people
            ForEach(visible, id: \.email) { person in
                HStack(spacing: 6) {
                    Text(person.email)
                        .font(.app(.body))
                        .foregroundStyle(person.isExternal ? .orange : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(person.email)
                    if person.isExternal { tag(localization.tr("mcp.confirm.external")) }
                    if person.isNew && proposal.kind != .new { tag(localization.tr("mcp.mail.confirm.new")) }
                }
            }
            if people.count > visible.count {
                Text(localization.tr("mcp.confirm.more", people.count - visible.count)).font(.app(.footnote)).foregroundStyle(.secondary)
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.app(.caption, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.orange.opacity(0.15)))
    }

    @ViewBuilder private var pendingFiles: some View {
        if !proposal.attachments.isEmpty {
            MCPMailAttachmentsBlock(proposal: proposal, localization: localization, onPreview: onPreview)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(localization.tr("mail.visual.edit")) { formatChoice.beginEditing() }
                .disabled(!armed)
                .fixedSize()
            if proposal.canOpenDraft {
                Button(action: onEdit) { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel(localization.tr("mcp.mail.confirm.edit"))
                    .buttonStyle(.borderless)
                    .disabled(!armed)
                    .foregroundStyle(Color.accentColor)
                    .help(localization.tr("mcp.mail.confirm.edit.help"))
                    .fixedSize()
            }
            Spacer(minLength: 4)
            Button(localization.tr("mcp.confirm.reject"), action: onReject)
                .keyboardShortcut(.cancelAction)
                .fixedSize()
            // No default-action shortcut: a stray Return must not send mail.
            Button(action: onConfirm) {
                // The widest label sizes the button, so the countdown does not make it jump.
                ZStack {
                    Text(Self.sendLabel(remaining: sendDelay, localization: localization)).hidden()
                    Text(Self.sendLabel(remaining: sendCountdown, localization: localization))
                }
                .monospacedDigit()
            }
                .buttonStyle(.borderedProminent)
                .tint(proposal.hasExternalRecipients || proposal.hasNewRecipients ? .orange : .accentColor)
                .disabled(editing || sendCountdown > 0)
                .help(sendCountdown > 0 ? localization.tr("mcp.mail.confirm.wait") : "")
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func note(_ text: String, icon: String, color: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).font(.app(.footnote)).frame(width: 12)
            Text(text).font(.app(.footnote)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }
}

enum MailConfirmationText {
    @MainActor
    static func date(_ date: Date?, localization: LocalizationService) -> String {
        guard let date else { return "" }
        return localization.formatDate(date, format: "d MMMM, HH:mm")
    }
}

private struct MailBodyHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MailFilesHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MailContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
