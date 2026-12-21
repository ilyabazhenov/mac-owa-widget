import SwiftUI

struct MailFormatPicker: View {
    @Binding var format: MailBodyFormat
    let localization: LocalizationService

    var body: some View {
        Picker(localization.tr("mail.format.policy"), selection: $format) {
            Text("HTML").tag(MailBodyFormat.html)
            Text(localization.tr("mail.format.short")).tag(MailBodyFormat.text)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }
}

struct MailHTMLPreview: View {
    let bodyHTML: MCPMailHTML
    @State private var height: CGFloat = 40

    var body: some View {
        MailMessageWebView(html: MailHTMLDocument.document(body: "<div style=\"font-size:16px\">" + bodyHTML.fragment + "</div>"), height: $height) { _ in }
            .frame(height: max(40, height))
            .background(Color.white)
    }
}

enum MailSignature {
    static func key(_ id: UUID) -> String { "mail-signature-" + id.uuidString }

    static func load(_ id: UUID, store: SecureStore = .shared) throws -> String {
        guard let data = try store.read(key(id)) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ source: String, id: UUID, store: SecureStore = .shared) throws {
        if !source.isEmpty {
            guard source.count <= 4000 else { throw MCPToolError("Signature too long") }
            _ = try MCPMailHTML(source)
        }
        try store.write(Data(source.utf8), name: key(id))
    }
}

/// Only the user edits the signature. The MCP client never receives it.
struct MailSignatureEditor: View {
    let accountID: UUID
    @EnvironmentObject private var localization: LocalizationService
    @State private var source = ""
    @State private var failed = false
    @State private var loaded = false

    var body: some View {
        Section(localization.tr("mail.settings.signature")) {
            TextField(localization.tr("mail.settings.signatureHint"), text: $source, axis: .vertical)
                .lineLimit(1...6)
                .disabled(!loaded)
                .onAppear {
                    do {
                        source = try MailSignature.load(accountID)
                        loaded = true
                    } catch { failed = true }
                }
                .onChange(of: source) { value in
                    guard loaded else { return }
                    do {
                        try MailSignature.save(value, id: accountID)
                        failed = false
                    } catch { failed = true }
                }
            if failed {
                Text(localization.tr("mail.settings.signatureError")).foregroundStyle(.red)
            } else if let parsed = try? MCPMailHTML(source) {
                ScrollView { MailHTMLPreview(bodyHTML: parsed) }.frame(maxHeight: 100)
            }
        }
    }
}
