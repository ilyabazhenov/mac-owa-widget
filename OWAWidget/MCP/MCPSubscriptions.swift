import Foundation

struct MCPChangeFilter {
    static let kinds = ["mail", "reply", "invitation", "rescheduled", "cancelled", "response", "conflict", "calendar"]
    static let mailKinds: Set<String> = ["mail", "reply", "response"]
    let events: Set<String>
    let keywords, senders, domains, threads: Set<String>
    let recipient: String?
    let attachments: Bool?
    var needsMail: Bool { !events.isDisjoint(with: Self.mailKinds) }
    var responseOnly: Bool { events.contains("response") && events.isDisjoint(with: ["mail", "reply"]) }
    var needsAddresses: Bool { !senders.isEmpty || !domains.isEmpty || recipient != nil }

    init(_ args: [String: JSONValue]) throws {
        func list(_ key: String) throws -> Set<String> {
            guard let raw = args[key] else { return [] }
            guard let values = raw.arrayValue, (1...50).contains(values.count) else { throw MCPToolError("Invalid list: " + key) }
            return try Set(values.map { value in
                guard let text = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      (1...256).contains(text.count) else { throw MCPToolError("Invalid value: " + key) }
                return text.lowercased()
            })
        }
        let unknown = Set(args.keys).subtracting(["events", "keywords", "senders", "domains", "thread_ids", "recipient", "has_attachments"])
        guard unknown.isEmpty else { throw MCPToolError("Unknown filter") }
        events = try list("events")
        guard !events.isEmpty, events.isSubset(of: Self.kinds) else { throw MCPToolError("Choose at least one supported event") }
        keywords = try list("keywords")
        senders = try list("senders")
        domains = try list("domains")
        threads = try list("thread_ids")
        recipient = args["recipient"]?.stringValue
        attachments = args["has_attachments"]?.boolValue
        guard args["recipient"] == nil || ["to", "cc"].contains(recipient ?? ""),
              args["has_attachments"] == nil || attachments != nil else { throw MCPToolError("Invalid recipient or has_attachments") }
        guard needsMail || (!needsAddresses && threads.isEmpty && attachments == nil) else {
            throw MCPToolError("Mail filters require a mail, reply or response event")
        }
    }

    func topic(_ value: String) -> Bool {
        keywords.isEmpty || keywords.contains { value.lowercased().contains($0) }
    }

    func matchesCalendar(_ change: MCPCalendarChange, json: JSONValue) -> Bool {
        let event = change.event
        guard topic(event.title) else { return false }
        if events.contains("calendar") { return true }
        if events.contains("conflict"), json["conflicts"]?.arrayValue?.isEmpty == false { return true }
        if events.contains("invitation"), change.kind == .created, json["needs_response"] == true { return true }
        if events.contains("rescheduled"), change.fields.contains("time"), !event.isEffectivelyCancelled { return true }
        return events.contains("cancelled") && (change.kind == .removed ||
            (event.isEffectivelyCancelled && change.fields.contains("cancelled")))
    }

    func matchesMail(_ change: MCPMailChange, thread: String) -> Bool {
        let row = change.conversation
        guard change.kind == .added || change.fields.contains("new_message"),
              topic(row.topic), threads.isEmpty || threads.contains(thread),
              attachments == nil || row.hasAttachments == attachments else { return false }
        return events.contains("mail") || (events.contains("reply") && change.fields.contains("new_message")) ||
            (events.contains("response") && row.itemClasses.contains { MailItemKind(itemClass: $0) == .meetingResponse })
    }

    func matchesAddress(_ sender: MailAddress?, to: [MailAddress], cc: [MailAddress], own: String?) -> Bool {
        let email = sender?.email?.lowercased() ?? ""
        guard senders.isEmpty || senders.contains(email) || senders.contains(sender?.displayName.lowercased() ?? ""),
              domains.isEmpty || (email.contains("@") && domains.contains(String(email.split(separator: "@").last ?? "")))
        else { return false }
        guard let recipient else { return true }
        guard let own, !own.isEmpty else { return false }
        return (recipient == "to" ? to : cc).contains { $0.email?.lowercased() == own.lowercased() }
    }
}

@MainActor
final class MCPListener {
    let owner: String
    let filter: MCPChangeFilter
    let filters: [String: JSONValue]
    let created: Date
    let label: String?
    let deadline: Date?
    var lastRead: Date?
    var delivered: Int64 = 0
    var expires: Date
    var reading = false
    var expiryTask: Task<Void, Never>?

    init(owner: String, arguments: [String: JSONValue], now: Date) throws {
        self.owner = owner
        self.created = now
        var args = arguments
        if let value = args.removeValue(forKey: "label") {
            guard let text = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...80).contains(text.count) else { throw MCPToolError("Use a label of 1 to 80 characters") }
            label = text
        } else { label = nil }
        if let value = args.removeValue(forKey: "ttl_seconds") {
            guard let seconds = value.intValue, (1...604800).contains(seconds) else {
                throw MCPToolError("Use ttl_seconds between 1 and 604800")
            }
            deadline = now.addingTimeInterval(TimeInterval(seconds))
        } else { deadline = nil }
        filters = args
        filter = try MCPChangeFilter(args)
        expires = min(now.addingTimeInterval(MCPInboxWatcher.activeSpan), deadline ?? .distantFuture)
    }

    func timing(_ coder: MCPDateCoder) -> [String: JSONValue] {
        ["expires_at": .string(coder.string(expires)), "deadline_at": .optional(deadline.map(coder.string))]
    }

    func summary(id: String, coder: MCPDateCoder) -> JSONValue {
        var row = timing(coder)
        row["subscription_id"] = .string(id)
        row["label"] = .optional(label)
        row["filters"] = .object(filters)
        row["created_at"] = .string(coder.string(created))
        row["last_read_at"] = .optional(lastRead.map(coder.string))
        row["status"] = .string(reading ? "waiting" : "idle")
        row["delivered"] = .int(delivered)
        return .object(row)
    }
}
