import AppKit

enum LANProtocol {
    static let review = MCPToolDefinition(
        name: "review_lan_pairing", title: "Review LAN pairing on this Mac",
        description: "Only when the user explicitly asks to pair a device, show the current code and ask the user on this Mac to approve or reject it.",
        inputSchema: ["type":"object", "properties":[:], "additionalProperties":false], isReadOnly: false
    )

    @MainActor static func confirm() -> MCPToolResult {
        let lan = MCPLAN.shared
        guard let item = lan.pending else { return .failure(MCPToolError("No pending connection")) }
        let locale = LocalizationService()
        let alert = NSAlert()
        alert.messageText = "\(lan.config.peer) · \(item.code)"
        alert.informativeText = locale.tr("lan.compare") + "\n" + locale.tr("lan.warning")
        alert.addButton(withTitle: locale.tr("lan.deny"))
        alert.addButton(withTitle: locale.tr("lan.allow"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = locale.tr("lan.mail")
        alert.suppressionButton?.state = .off
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else {
            if lan.pending?.id == item.id { lan.cancel() }
            return .success(["approved":false])
        }
        return .success(["approved":.bool(lan.approve(item.id, mail: alert.suppressionButton?.state == .on))])
    }

    static func networkTool(_ tool: MCPToolDefinition) -> MCPToolDefinition {
        guard tool.name == "prepare_mail", var schema = tool.inputSchema.objectValue,
              var properties = schema["properties"]?.objectValue else { return tool }
        properties["attachments"] = [
            "type":"array", "maxItems":10, "items":[
                "type":"object", "properties":["attachment_id":["type":"string"]],
                "required":["attachment_id"], "additionalProperties":false
            ]
        ]
        properties["attachment_files"] = [
            "type":"array", "maxItems":5, "description":"Client files, 6 MiB total. Never pass server paths.",
            "items":["type":"object", "properties":["name":["type":"string"],"base64":["type":"string"]],
                     "required":["name","base64"], "additionalProperties":false]
        ]
        schema["properties"] = .object(properties)
        return MCPToolDefinition(name: tool.name, title: tool.title, description: String(tool.description.components(separatedBy: " " + "`attachments` adds files").first ?? tool.title)
            + " Use attachments with attachment_id for mailbox files, or attachment_files with name and base64 for uploads. No Mac paths.",
                                 inputSchema: .object(schema), isReadOnly: false)
    }

    static func allowsAttachments(_ arguments: [String: JSONValue]) -> Bool {
        guard arguments["attachment_paths"] == nil else { return false }
        guard let value = arguments["attachments"], value != .null else { return true }
        return value.arrayValue?.allSatisfy {
            $0.objectValue?.count == 1 && $0["attachment_id"]?.stringValue != nil
        } == true
    }

    static func dispatch(_ data: Data, peer: String, mail: Bool, base: MCPToolbox) async -> LANResponse {
        guard let message = JSONLine.decode(data), message["jsonrpc"] == "2.0",
              let method = message["method"]?.stringValue else { return LANResponse(400) }
        guard let settings = base.settings?.current, settings.serverEnabled else { return LANResponse(403) }
        let allowMail = mail && settings.mailRead
        let handler = MCPProtocolHandler(
            serverName: "owa-lan", serverTitle: "OWA Widget",
            serverVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev",
            instructions: "Use get_changes for polling. Send files as attachment_files with name and base64. Never retry mutations after a timeout.",
            tools: base.tools.filter { allowMail || !MCPMailTools.toolNames.contains($0.name) || $0.name == "get_mail_attachment" }.map(networkTool)
        )
        var session = MCPSessionState()
        if method != "initialize" { session.era = .legacy(version: MCPProtocolHandler.legacyVersions[0]) }
        let reply: JSONValue
        switch handler.handle(message, session: &session) {
        case .none, .cancel: return LANResponse(202)
        case .reply(let value):
            if var envelope = value.objectValue, var result = envelope["result"]?.objectValue,
               result["capabilities"] != nil {
                result["capabilities"] = ["tools":[:]]
                envelope["result"] = .object(result)
                reply = .object(envelope)
            } else { reply = value }
        case .callTool(let id, let name, let arguments, let modern):
            let result: MCPToolResult
            let client = "LAN \(peer)"
            let needsMail = await base.mailTools?.readsMail(tool: name, arguments: arguments) == true
            if !allowsAttachments(arguments) {
                result = .failure(MCPToolError("Local paths are unavailable. Use attachment_files."))
                await base.recordCall(name, client, true)
            } else if needsMail && !allowMail {
                result = .failure(.mailNotAllowed, "Mail access was not granted to this device.")
                await base.recordCall(name, client, true)
            } else {
                result = await base.callTool(name: name, arguments: arguments, client: client,
                                             mailAccess: !settings.mailRead ? .off : allowMail ? .allowed : .notAllowed)
            }
            reply = handler.toolCallResponse(id: id, result: result, modern: modern)
        default:
            reply = JSONRPC.error(id: message["id"] ?? .null, code: -32601, message: "Subscriptions unavailable")
        }
        return LANResponse(200, JSONLine.encode(reply))
    }
}

enum LANUpload {
    static func files(_ value: JSONValue) throws -> [MailOutgoingFile] {
        guard let items = value.arrayValue, items.count <= 5 else { throw MCPToolError("Expected up to five files") }
        var seen = Set<String>()
        var remaining = 6 * 1024 * 1024
        return try items.map { item in
            guard let name = item["name"]?.stringValue, !name.isEmpty, name.utf8.count <= 255,
                  name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"), !name.contains(":"),
                  !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !MCPMeetingTextPolicy.containsHiddenCharacters(name),
                  !MCPMeetingTextPolicy.containsBidiControls(name), seen.insert(name.lowercased()).inserted,
                  let encoded = item["base64"]?.stringValue, encoded.utf8.count <= 4 * ((remaining + 2) / 3),
                  let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= remaining
            else { throw MCPToolError("Invalid upload. Use unique plain filenames and base64, up to 6 MiB total.") }
            remaining -= data.count
            return MailOutgoingFile(name: name, contentType: MailOutgoingFile.contentType(forName: name), data: data)
        }
    }
}
