import SwiftUI
import WebKit

/// Only user edits can produce the editor's restricted typography tokens.
struct MailBodyRevision: Equatable, Sendable {
    let source: String?
    let formatted: MCPMailHTML?
    let text: String

    init(html: String) throws {
        let checked = try MCPMailHTML(html, fromEditor: true)
        source = html
        formatted = checked
        text = checked.text
    }

    @MainActor init(plain: String) throws {
        let text = MCPMailTools.normalizedBody(plain)
        guard text.count <= MCPMailTools.maxOutgoingBodyCharacters,
              !MCPMeetingTextPolicy.containsHiddenCharacters(text),
              !MCPMeetingTextPolicy.containsBidiControls(text) else {
            throw MCPToolError("Invalid message text")
        }
        self.text = text
        source = nil
        formatted = nil
    }
}

@MainActor
private final class MailEditorSession: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var ready = false
    @Published var failed = false
    @Published var busy = false
    private weak var browser: WKWebView?
    private var initial = ""
    private var russian = false

    func makeView(fragment: String, locale: Locale) -> WKWebView {
        initial = fragment
        russian = locale.language.languageCode?.identifier == "ru"
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        MailContentBlocker.apply(to: config.userContentController)
        let web = WKWebView(frame: .zero, configuration: config)
        browser = web
        web.navigationDelegate = self
        // Only a bundled, hash-pinned script runs. No mail content in the document source.
        if let file = Bundle.main.url(forResource: "MailEditor", withExtension: "html"),
           let page = try? String(contentsOf: file, encoding: .utf8) {
            web.loadHTMLString(page, baseURL: nil)
        } else {
            Task { @MainActor in self.failed = true }
        }
        return web
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" &&
                        navigationAction.navigationType == .other && !ready ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.callAsyncJavaScript("window.startEditor(fragment, russian); return true",
                                    arguments: ["fragment": initial, "russian": russian], in: nil, in: .page) { [weak self] result in
            switch result {
            case .success: self?.ready = true
            case .failure: self?.failed = true
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        ready = false
        failed = true
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        failed = true
    }

    func finish(_ apply: @escaping (MailBodyRevision?) -> Void) {
        guard ready, let browser, !busy else { return }
        busy = true
        browser.evaluateJavaScript("window.editorResult()") { [weak self] value, error in
            guard let self else { return }
            self.busy = false
            guard error == nil, let source = value as? String else { self.failed = true; return }
            if source.isEmpty { apply(nil); return }
            do { apply(try MailBodyRevision(html: source)) }
            catch { self.failed = true }
        }
    }
}

private struct VisualMailWebView: NSViewRepresentable {
    let session: MailEditorSession
    let fragment: String
    let locale: Locale
    func makeNSView(context: Context) -> WKWebView { session.makeView(fragment: fragment, locale: locale) }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct MailVisualEditor: View {
    let localization: LocalizationService
    let format: MailBodyFormat
    let formatted: MCPMailHTML?
    let text: String
    let finish: (MailBodyRevision?) -> Void
    @StateObject private var session = MailEditorSession()
    @State private var plain = ""

    var body: some View {
        VStack(spacing: 8) {
            if format == .html {
                VisualMailWebView(session: session, fragment: formatted?.fragment ??
                    RichTextHTML.escape(text).replacingOccurrences(of: "\n", with: "<br>"),
                    locale: localization.locale)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                TextEditor(text: $plain).font(.app(.body)).onAppear { plain = text }
            }
            if session.failed {
                Text(localization.tr("mail.visual.error")).foregroundStyle(.red).font(.app(.footnote))
            }
            HStack {
                Button(localization.tr("mail.visual.cancel")) { finish(nil) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(localization.tr("mail.visual.done")) {
                    if format == .html { session.finish(finish) }
                    else if plain == text { finish(nil) }
                    else if let edit = try? MailBodyRevision(plain: plain) { finish(edit) }
                    else { session.failed = true }
                }
                .buttonStyle(.borderedProminent)
                .disabled(format == .html && !session.ready)
            }.disabled(session.busy)
        }
    }
}
