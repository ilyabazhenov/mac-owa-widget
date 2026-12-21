import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A file attached in the compose window, with where it came from for Quick Look.
struct MailComposeAttachment: Identifiable, Equatable, Sendable {
    let file: MailOutgoingFile
    /// The file on disk the bytes were read from; shown in Quick Look.
    let url: URL?

    var id: UUID { file.id }
}

/// Reads picked or dropped files off the main thread: a 30 MB file must not stall the window.
enum MailComposeFileReader {
    struct Outcome: Sendable {
        var attachments: [MailComposeAttachment] = []
        /// Names that could not be read (a folder, no permission, gone).
        var failed: [String] = []
        /// Names of files over `MailOutgoing.maxFileBytes`.
        var tooLarge: [String] = []
    }

    static func read(_ urls: [URL]) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            var outcome = Outcome()
            for url in urls {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true, (values?.fileSize ?? 0) > MailOutgoing.maxFileBytes {
                    outcome.tooLarge.append(url.lastPathComponent)
                    continue
                }
                guard values?.isRegularFile == true,
                      let data = try? Data(contentsOf: url, options: .mappedIfSafe)
                else {
                    outcome.failed.append(url.lastPathComponent)
                    continue
                }
                let name = url.lastPathComponent
                outcome.attachments.append(MailComposeAttachment(
                    file: MailOutgoingFile(name: name, contentType: MailOutgoingFile.contentType(forName: name), data: data),
                    url: url
                ))
            }
            return outcome
        }.value
    }
}

/// The attachments above the text: each file with its size and a cross, the original's files on
/// a forward (removable, and back with "Restore"), and the total against the limit.
struct MailComposeAttachmentStrip: View {
    @ObservedObject var model: MailComposeModel
    @EnvironmentObject private var localization: LocalizationService

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 6) {
                ForEach(model.originalAttachments) { info in
                    originalChip(info)
                }
                ForEach(model.attachments) { attachment in
                    chip(attachment)
                }
            }
            HStack(spacing: 6) {
                Text(localization.tr(
                    "mail.compose.attachments.total",
                    model.attachmentCount,
                    ByteCountFormatter.string(fromByteCount: Int64(model.attachmentBytes), countStyle: .file),
                    ByteCountFormatter.string(fromByteCount: Int64(MailOutgoing.maxAttachmentBytes), countStyle: .file)
                ))
                .foregroundStyle(model.attachmentsTooLarge ? Color.red : Color.secondary)
                if model.attachmentsTooLarge {
                    Text(localization.tr("mail.compose.attachments.tooLarge")).foregroundStyle(.red)
                }
                if !model.oversizedFiles.isEmpty {
                    Text(localization.tr(
                        "mail.compose.attachments.fileTooLarge",
                        ByteCountFormatter.string(fromByteCount: Int64(MailOutgoing.maxFileBytes), countStyle: .file),
                        model.oversizedFiles.joined(separator: ", ")
                    ))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                }
                if !model.unreadableFiles.isEmpty {
                    Text(localization.tr("mail.compose.attachments.unreadable", model.unreadableFiles.joined(separator: ", ")))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            .font(.app(.caption))
        }
    }

    private func chip(_ attachment: MailComposeAttachment) -> some View {
        HStack(spacing: 4) {
            Button {
                if let url = attachment.url { MailQuickLook.shared.show(url) }
            } label: {
                HStack(spacing: 4) {
                    Image(nsImage: Self.icon(forName: attachment.file.name))
                        .resizable()
                        .frame(width: 14, height: 14)
                    Text(attachment.file.name).lineLimit(1).truncationMode(.middle)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.file.data.count), countStyle: .file))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(localization.tr("mail.compose.attachments.preview"))
            removeButton { model.removeAttachment(attachment.id) }
        }
        .modifier(ChipBackground(dimmed: false))
    }

    private func originalChip(_ info: MailAttachmentInfo) -> some View {
        let removed = model.removedOriginalIDs.contains(info.id)
        return HStack(spacing: 4) {
            Image(nsImage: Self.icon(forName: info.name))
                .resizable()
                .frame(width: 14, height: 14)
                .opacity(removed ? 0.4 : 1)
            Text(info.name).lineLimit(1).truncationMode(.middle)
                .strikethrough(removed)
                .foregroundStyle(removed ? Color.secondary : Color.primary)
            Text(ByteCountFormatter.string(fromByteCount: Int64(info.size), countStyle: .file))
                .foregroundStyle(.secondary)
            if removed {
                Button(localization.tr("mail.compose.attachments.restore")) { model.restoreOriginal(info.id) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
            } else {
                removeButton { model.removeOriginal(info.id) }
            }
        }
        .modifier(ChipBackground(dimmed: removed))
        .help(localization.tr("mail.compose.attachments.fromOriginal"))
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.app(.micro, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(localization.tr("mail.compose.attachments.remove"))
        .accessibilityLabel(localization.tr("mail.compose.attachments.remove"))
    }

    static func icon(forName name: String) -> NSImage {
        let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }

    private struct ChipBackground: ViewModifier {
        let dimmed: Bool
        func body(content: Content) -> some View {
            content
                .font(.app(.footnote))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor).opacity(dimmed ? 0.5 : 1)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                .frame(maxWidth: 260, alignment: .leading)
        }
    }
}
