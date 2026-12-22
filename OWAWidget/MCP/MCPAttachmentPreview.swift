import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The files of prepare_mail's panel: each with its size and where it came from, a way to look
/// at it, and warnings about programs, disguised files and files going outside the organization.
struct MCPMailAttachmentsBlock: View {
    let proposal: MCPMailProposal
    let localization: LocalizationService
    let onPreview: (MCPOutgoingAttachment) -> Void
    var onRemove: ((UUID) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(localization.tr(
                "mcp.mail.confirm.files",
                proposal.attachments.count,
                ByteCountFormatter.string(fromByteCount: Int64(proposal.attachmentBytes), countStyle: .file)
            ))
            .font(.app(.footnote, weight: .medium))
            .foregroundStyle(.secondary)
            ForEach(proposal.attachments) { attachment in
                row(attachment)
            }
            if proposal.hasExternalRecipients || !proposal.externalCheckAvailable {
                if proposal.hasDiskFiles {
                    warning(localization.tr("mcp.mail.confirm.files.external.disk"))
                }
                let fromMailbox = proposal.attachments.filter { !$0.isFromDisk }
                if !fromMailbox.isEmpty {
                    warning(localization.tr("mcp.mail.confirm.files.external.mailbox", fromMailbox.map(\.file.name).joined(separator: ", ")))
                }
            }
        }
    }

    private func row(_ attachment: MCPOutgoingAttachment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: (attachment.file.name as NSString).pathExtension) ?? .data))
                    .resizable()
                    .frame(width: 16, height: 16)
                Button { onPreview(attachment) } label: {
                    Text(attachment.file.name)
                        .font(.app(.body))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help(attachment.file.name)
                Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.file.data.count), countStyle: .file))
                    .font(.app(.footnote))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Spacer(minLength: 4)
                Button(localization.tr("mcp.mail.confirm.files.preview")) { onPreview(attachment) }
                    .buttonStyle(.borderless)
                    .font(.app(.footnote))
                    .fixedSize()
                if let onRemove {
                    Button { onRemove(attachment.id) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                        .help(localization.tr("mail.compose.attachments.remove"))
                        .accessibilityLabel(localization.tr("mail.compose.attachments.remove"))
                }
                if case .disk(let path, _) = attachment.origin {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help(localization.tr("mcp.mail.confirm.files.finder"))
                }
            }
            Text(originText(attachment.origin))
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 22)
            ForEach(attachment.warnings, id: \.self) { kind in
                warning(localization.tr(kind == .program ? "mcp.mail.confirm.files.program" : "mcp.mail.confirm.files.mismatch"))
                    .padding(.leading, 22)
            }
        }
    }

    private func originText(_ origin: MCPOutgoingAttachment.Origin) -> String {
        switch origin {
        case .disk(_, let folder): localization.tr("mcp.mail.confirm.files.fromDisk", folder)
        case .mail(let subject, let from): localization.tr("mcp.mail.confirm.files.fromMail", subject, from)
        case .meeting(let title): localization.tr("mcp.mail.confirm.files.fromMeeting", title)
        case .mailbox: localization.tr("mcp.mail.confirm.files.fromMailbox")
        }
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").font(.app(.footnote)).frame(width: 12)
            Text(text).font(.app(.footnote)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.orange)
    }
}

/// A file of prepare_mail's panel, shown inside OWA Widget: not opened in another app, and above
/// the panel (which floats, so the shared Quick Look panel would come up behind it). Hidden from
/// screen sharing like the panel. It shows a sealed copy of exactly the bytes that would be
/// uploaded, deleted when the window closes.
@MainActor
final class MCPAttachmentPreviewWindow: NSObject, NSWindowDelegate {
    private var window: NSPanel?
    private var copy: URL?

    func show(_ attachment: MCPOutgoingAttachment, above parent: NSWindow?) {
        close()
        guard let url = try? MailAttachmentFiles.writeCopy(
            attachment.file.data, name: attachment.file.name, under: MailAttachmentFiles.assistantPreviewDirectory
        ) else { return }
        copy = url
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 720),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = attachment.file.name
        panel.level = NSWindow.Level((parent?.level ?? .floating).rawValue + 1)
        panel.sharingType = .none
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        if let preview = QLPreviewView(frame: panel.contentLayoutRect, style: .normal) {
            preview.autoresizingMask = [.width, .height]
            preview.previewItem = url as NSURL
            panel.contentView = preview
        }
        if let parent {
            let frame = parent.frame
            panel.setFrameTopLeftPoint(NSPoint(x: max(0, frame.minX - 660), y: frame.maxY))
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        window = panel
    }

    func close() {
        guard let window else { return }
        self.window = nil
        (window.contentView as? QLPreviewView)?.close()
        window.delegate = nil
        window.close()
        removeCopy()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSPanel) === window else { return }
        (window?.contentView as? QLPreviewView)?.close()
        window = nil
        removeCopy()
    }

    private func removeCopy() {
        if let copy { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        copy = nil
    }
}
