import Foundation

/// Only canonical fragments can reach the Exchange serializers. Never send input markup verbatim.
struct MCPMailHTML: Equatable, Sendable {
    let fragment: String
    let preview: String
    let text: String

    init(_ source: String, fromEditor: Bool = false) throws {
        let invalid = MCPToolError("Use simple, balanced HTML. No CSS, scripts, images, hidden text or unsupported attributes.")
        guard source.utf8.count <= 100_000, !source.contains("<!"), !source.contains("<?") else { throw invalid }
        let input = source.replacingOccurrences(of: "<br>", with: "<br/>")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        let parser = XMLParser(data: Data("<root>\(input)</root>".utf8))
        let writer = Writer()
        writer.fromEditor = fromEditor
        parser.delegate = writer
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), parser.parserError == nil, !writer.failed, writer.stack.isEmpty,
              !writer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !MCPMeetingTextPolicy.containsHiddenCharacters(writer.text),
              !MCPMeetingTextPolicy.containsBidiControls(writer.text) else { throw invalid }
        fragment = writer.html
        preview = writer.preview
        text = writer.text
    }

    private final class Writer: NSObject, XMLParserDelegate {
        var fromEditor = false
        // The editor emits tokens, never CSS supplied by a message or the clipboard.
        private func editorStyle(_ name: String, _ attributes: [String:String]) -> String? {
            guard fromEditor, attributes.count == 1, let (key, value) = attributes.first else { return nil }
            let property: String
            switch (name, key) {
            case ("span", "data-color") where ["#164eaa","#a61b29","#116438","#663399"].contains(value):
                property = "color"
            case ("span", "data-bg") where ["#fff2a8","#d2efdc","#dbeafe"].contains(value):
                property = "background-color"
            case ("span", "data-size") where ["9pt","11pt","13pt","16pt","20pt","24pt"].contains(value):
                property = "font-size"
            case (_, "data-align") where ["p","div","h1","h2","h3"].contains(name) && ["left","center","right"].contains(value):
                property = "text-align"
            default: return nil
            }
            return "\(key)=\"\(value)\" style=\"\(property):\(value)\""
        }

        var stack: [String] = []
        var html = ""
        var preview = ""
        var linkLabel = ""

        private func emit(_ markup: String) {
            html += markup
            preview += markup
        }
        var text = ""
        var failed = false
        var link: String?
        var nodes = 0
        private var pendingBreaks = 0
        private var breaks = 0
        private var visibleSegments = 0
        private struct BlockStart {
            let html, preview, text: String.Index
            let visibleSegments, breaks: Int
        }
        private var blocks: [Int: BlockStart] = [:]


        // Paragraph margins collapse. Defer them so the last paragraph has no trailing gap.
        private func boundary(_ name: String) {
            if ["p","h1","h2","h3","blockquote"].contains(name) { pendingBreaks = 2 }
            if ["li", "tr", "div", "table", "ul", "ol"].contains(name) {
                pendingBreaks = max(pendingBreaks, 1)
            }
        }

        private func appendText(_ value: String) {
            if pendingBreaks > 0 {
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if !text.isEmpty {
                    if pendingBreaks == 2 && !text.hasSuffix("\n\n") && text.hasSuffix("\n") { text += "\n" }
                    if !text.hasSuffix("\n") { text += String(repeating: "\n", count: pendingBreaks) }
                }
                pendingBreaks = 0
            }
            text += value
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            nodes += 1
            guard nodes <= 1500, stack.count < 24 else { fail(parser); return }
            if stack.isEmpty, name == "root" { stack.append(name); return }
            let style = editorStyle(name, attributes)
            guard !stack.isEmpty, stack.last != "br", name == "a" || attributes.isEmpty || style != nil else { fail(parser); return }
            if ["p", "div", "li", "tr", "ul", "ol", "table", "h1", "h2", "h3", "blockquote"].contains(name) {
                blocks[stack.count] = BlockStart(html: html.endIndex, preview: preview.endIndex,
                                                 text: text.endIndex, visibleSegments: visibleSegments, breaks: breaks)
            }
            boundary(name)
            if let style {
                emit("<\(name) \(style)>")
                stack.append(name)
                return
            }
            switch name {
            case "h1", "h2", "h3", "blockquote":
                guard fromEditor else { fail(parser); return }
                emit("<\(name)>")
            case "p", "div", "b", "strong", "i", "em", "u", "s", "ul", "ol", "li", "tr", "thead", "tbody":
                emit("<\(name)>")
            case "table":
                guard !stack.contains("table") else { fail(parser); return }
                emit("<table style=\"border-collapse:collapse\">")
            case "td", "th":
                emit("<\(name) style=\"border:1px solid #888;padding:4px\">")
            case "br":
                if visibleSegments > 0 && breaks < 2 {
                    emit("<br>")
                    text += "\n"
                    breaks += 1
                    pendingBreaks = max(0, pendingBreaks - 1)
                }
            case "a":
                guard link == nil, attributes.count == 1, let href = attributes["href"],
                      href.utf8.count <= 2048, href.utf8.allSatisfy({ (33...126).contains($0) }),
                      let url = URL(string: href), let scheme = url.scheme?.lowercased(),
                      ["https", "http"].contains(scheme), url.host != nil, url.user == nil, url.password == nil
                else { fail(parser); return }
                link = url.absoluteString
                emit("<a href=\"\(RichTextHTML.escape(url.absoluteString))\">")
            default: fail(parser); return
            }
            stack.append(name)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard stack.last != "br" else { fail(parser); return }
            let value = string.replacingOccurrences(of: "\u{00a0}", with: " ")
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                visibleSegments += 1
                breaks = 0
            } else if breaks > 0 || pendingBreaks > 0 || visibleSegments == 0 { return }
            if link != nil { linkLabel += value }
            appendText(value)
            emit(RichTextHTML.escape(value))
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard stack.popLast() == name else { fail(parser); return }
            if name == "root" || name == "br" { return }
            // Drop visually empty blocks, including nested markup and whitespace entities.
            if let start = blocks.removeValue(forKey: stack.count), start.visibleSegments == visibleSegments {
                html.removeSubrange(start.html...)
                preview.removeSubrange(start.preview...)
                text.removeSubrange(start.text...)
                breaks = start.breaks
                return
            }
            emit("</\(name)>")
            if name == "a", let destination = link {
                guard !linkLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { fail(parser); return }
                // A friendly label must never conceal the actual destination in the preview.
                if linkLabel != destination {
                    appendText(" (\(destination))")
                    preview += " (\(RichTextHTML.escape(destination)))"
                }
                linkLabel = ""
                link = nil
            }
            boundary(name)
            if ["td", "th"].contains(name) { text += " " }
        }

        private func fail(_ parser: XMLParser) {
            failed = true
            parser.abortParsing()
        }
    }
}
