import Foundation

/// `get_changes`: what changed in the calendar and the inbox since the client's last cursor.
///
/// Read from `MCPChangeFeed`, which the app's own sync fills: the calendar part costs no request
/// to Exchange. The mail part keeps `MCPInboxWatcher` running while the client asks, and only for
/// a client the user allowed to read mail — this tool never asks that question itself.
@MainActor
final class MCPChangeTools {
    nonisolated static let toolName = "get_changes"
    nonisolated static let defaultLimit = 200
    nonisolated static let maxLimit = 500

    /// Whether this client's answer may carry mail.
    enum MailAccess: Sendable {
        case allowed
        /// Mail for assistants is off in the settings.
        case off
        /// The user has not allowed this client to read mail (or not answered yet).
        case notAllowed
    }

    private var listeners: [String: MCPListener] = [:]
    private let calendarService: CalendarService
    private let calendarTools: MCPCalendarTools
    private let mailTools: MCPMailTools?
    private let watcher: MCPInboxWatcher?
    private let isEnabled: () -> Bool
    private let clock: () -> Date
    private let timeZoneProvider: () -> TimeZone
    private let checkInterval: () -> TimeInterval

    init(
        calendarService: CalendarService,
        calendarTools: MCPCalendarTools,
        mailTools: MCPMailTools?,
        watcher: MCPInboxWatcher?,
        isEnabled: @escaping () -> Bool,
        checkInterval: @escaping () -> TimeInterval = { MCPInboxWatcher.defaultInterval },
        clock: @escaping () -> Date = { Date() },
        timeZone: @escaping () -> TimeZone = { AppTimeZone.zone }
    ) {
        self.calendarService = calendarService
        self.calendarTools = calendarTools
        self.mailTools = mailTools
        self.watcher = watcher
        self.isEnabled = isEnabled
        self.checkInterval = checkInterval
        self.clock = clock
        self.timeZoneProvider = timeZone
    }

    var feed: MCPChangeFeed { calendarService.changeFeed }

    func call(arguments: [String: JSONValue], mail access: MailAccess) -> MCPToolResult {
        guard isEnabled() else { return .failure(.serverDisabled, MCPCalendarTools.disabledMessage) }
        let cursor: String?
        switch arguments["since_cursor"] {
        case nil, .null?: cursor = nil
        case .string(let value)?: cursor = value
        default: return .failure(.invalidArgument, "`since_cursor` must be a string: the `cursor` of the previous get_changes answer")
        }
        var limit = Self.defaultLimit
        if let raw = arguments["limit"] {
            guard let value = raw.intValue, (1...Self.maxLimit).contains(value) else {
                return .failure(.invalidArgument, "`limit` must be an integer from 1 to \(Self.maxLimit)")
            }
            limit = value
        }

        let now = clock()
        let coder = MCPDateCoder(timeZone: timeZoneProvider())
        var mailState = mailStatus(access)
        if access == .allowed, let watcher, mailTools != nil {
            mailState = watcher.touch().rawValue
        }
        let includeMail = mailState == MCPInboxWatcher.State.watching.rawValue
        let page = feed.page(since: cursor, limit: limit, includeMail: includeMail)

        var changes: [JSONValue] = []
        for entry in page.entries {
            switch entry.change {
            case .calendar(let change):
                changes.append(calendarTools.changeJSON(entry, change, now: now, coder: coder))
            case .mail(let change):
                if let mailTools { changes.append(mailTools.changeJSON(entry, change, coder: coder)) }
            }
        }

        var result = calendarTools.statusFields(now: now, coder: coder)
        result["cursor"] = .string(page.cursor)
        result["reset"] = .bool(page.reset != nil)
        if let reset = page.reset { result["reset_reason"] = .string(reset.rawValue) }
        result["has_more"] = .bool(page.hasMore)
        result["changes"] = .array(changes)
        result["calendar"] = ["state": .string(feed.hasCalendarBaseline ? "watching" : "waiting_for_first_sync")]
        var mail: [String: JSONValue] = ["state": .string(mailState)]
        if includeMail || mailState == MCPInboxWatcher.State.starting.rawValue {
            let checked = calendarService.mailAccounts.compactMap { watcher?.checkedAt($0.id) }.min()
            mail["checked_at"] = .optional(checked.map(coder.string))
            mail["check_every_seconds"] = .int(Int64(checkInterval().rounded()))
        }
        result["mail"] = .object(mail)
        // The switches ring the subscription too: a client re-reads them here.
        result["settings"] = calendarTools.settingsJSON()
        return .success(result)
    }

    private func mailStatus(_ access: MailAccess) -> String {
        switch access {
        case .allowed: mailTools == nil || watcher == nil ? "off" : MCPInboxWatcher.State.starting.rawValue
        case .off: "off"
        case .notAllowed: "not_allowed"
        }
    }
}

extension MCPChangeTools {
    nonisolated static func handles(_ name: String, _ args: [String: JSONValue]) -> Bool {
        ["subscribe", "list_subscriptions", "wait_for_changes", "unsubscribe"].contains(name) ||
            (name == toolName && args["subscription_id"] != nil)
    }

    func invalidate(owner: String? = nil, mailOnly: Bool = false) {
        for (id, listener) in listeners where (owner == nil || listener.owner == owner) && (!mailOnly || listener.filter.needsMail) {
            removeListener(id)
        }
    }

    private func removeListener(_ id: String) {
        listeners.removeValue(forKey: id)?.expiryTask?.cancel()
        watcher?.release(id)
        feed.cancelWait(id)
    }

    private func renew(_ id: String, _ listener: MCPListener) {
        listener.expiryTask?.cancel()
        let now = clock()
        listener.expires = min(now.addingTimeInterval(MCPInboxWatcher.activeSpan), listener.deadline ?? .distantFuture)
        if listener.filter.needsMail { watcher?.touch(subscription: id, until: listener.expires) }
        let delay = listener.expires.timeIntervalSince(now)
        listener.expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.removeListener(id)
        }
    }

    /// The caller holds its cursor. Retrying a lost response never consumes another reader's events.
    func subscription(_ name: String, _ args: [String: JSONValue], owner: String,
                      access: () -> MailAccess?) async -> MCPToolResult {
        do {
            for (id, sub) in listeners where sub.expires <= clock() { removeListener(id) }
            let coder = MCPDateCoder(timeZone: timeZoneProvider())
            if name == "list_subscriptions" {
                guard isEnabled(), let current = access() else { throw MCPToolError(.clientNotApproved, "Access ended") }
                let rows = listeners.filter { $0.value.owner == owner && (!$0.value.filter.needsMail || current == .allowed) }
                    .sorted { $0.value.created < $1.value.created }
                    .map { $0.value.summary(id: $0.key, coder: coder) }
                return .success(["subscriptions": .array(rows)])
            }
            func check(_ filter: MCPChangeFilter) throws {
                try Task.checkCancellation()
                guard isEnabled(), let current = access() else { throw MCPToolError(.clientNotApproved, "Access ended") }
                if filter.needsMail {
                    guard current == .allowed else { throw MCPToolError(.mailNotAllowed, "Reading mail is not allowed for this client") }
                    guard mailTools != nil, let watcher, watcher.state != .unavailable else {
                        throw MCPToolError(.notReady, "Mailbox unavailable")
                    }
                }
            }
            if name == "subscribe" {
                let listener = try MCPListener(owner: owner, arguments: args, now: clock())
                let filter = listener.filter
                try check(filter)
                guard listeners.count < 64 else { throw MCPToolError(.busy, "Too many subscriptions") }
                let id = UUID().uuidString
                listeners[id] = listener
                renew(id, listener)
                let current = feed.page(since: nil, limit: 1, includeMail: filter.needsMail)
                var result = listener.timing(coder)
                result["subscription_id"] = .string(id)
                result["cursor"] = .string(current.cursor)
                result["idle_seconds"] = .int(Int64(MCPInboxWatcher.activeSpan))
                result["mail_state"] = .string(filter.needsMail ? watcher?.state.rawValue ?? "unavailable" : "unused")
                return .success(result)
            }
            guard let id = args["subscription_id"]?.stringValue, let listener = listeners[id], listener.owner == owner else {
                throw MCPToolError("Unknown or expired subscription. Subscribe again.")
            }
            if name == "unsubscribe" {
                removeListener(id)
                return .success(["unsubscribed": true])
            }
            guard !listener.reading else { throw MCPToolError(.busy, "A read is already running") }
            guard var cursor = args["since_cursor"]?.stringValue, !cursor.isEmpty else { throw MCPToolError("Pass the last cursor as since_cursor") }
            let seconds = name == "wait_for_changes" ? (args["timeout_seconds"]?.intValue ?? (args["timeout_seconds"] == nil ? 25 : -1)) : 0
            let limit = args["limit"]?.intValue ?? (args["limit"] == nil ? 25 : 0)
            guard (1...500).contains(limit), name == "get_changes" || (1...40).contains(seconds) else {
                throw MCPToolError("Use limit 1...500 and timeout_seconds 1...40")
            }
            renew(id, listener)
            listener.lastRead = clock()
            listener.reading = true
            defer { listener.reading = false }
            let filter = listener.filter
            let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            func verify() throws {
                guard listeners[id] === listener, listener.expires > clock() else { throw MCPToolError(.cancelled, "Subscription ended") }
                try check(filter)
            }
            while true {
                try verify()
                let revision = feed.lastSeq
                let page = feed.page(since: cursor, limit: min(limit, filter.needsAddresses || filter.responseOnly ? 5 : 50), includeMail: filter.needsMail)
                var matches: [JSONValue] = []
                var unavailable: [JSONValue] = []
                for entry in page.entries {
                    switch entry.change {
                    case .calendar(let change):
                        let json = calendarTools.changeJSON(entry, change, now: clock(), coder: coder)
                        if filter.matchesCalendar(change, json: json) { matches.append(json) }
                    case .mail(let change):
                        guard let mailTools, filter.matchesMail(change, thread: mailTools.handle(change.conversation.id)) else { continue }
                        if filter.needsAddresses || (filter.responseOnly && Set(change.conversation.itemClasses).count > 1) {
                            try verify()
                            do {
                                let matched = try await mailTools.matchesSubscription(change, filter: filter)
                                try verify()
                                guard matched else { continue }
                            } catch MailError.notFound {
                                unavailable.append(.int(Int64(entry.seq)))
                                continue
                            }
                        }
                        matches.append(mailTools.changeJSON(entry, change, coder: coder))
                    }
                }
                cursor = page.cursor
                if page.reset != nil || !unavailable.isEmpty || page.hasMore || !matches.isEmpty || ContinuousClock.now >= deadline {
                    try verify()
                    var output: [String: JSONValue] = ["changes": .array(matches), "cursor": .string(cursor),
                        "reset": .bool(page.reset != nil), "has_more": .bool(page.hasMore)]
                    if !unavailable.isEmpty { output["unavailable_sequences"] = .array(unavailable) }
                    if let reset = page.reset { output["reset_reason"] = .string(reset.rawValue) }
                    if filter.needsMail { output["mail_state"] = .string(watcher?.state.rawValue ?? "unavailable") }
                    listener.delivered += Int64(matches.count)
                    return .success(output)
                }
                try verify()
                await feed.wait(id, after: revision, until: deadline)
            }
        } catch let error as MCPToolError { return .failure(error) }
        catch is CancellationError { return .failure(.cancelled, "Wait cancelled") }
        catch { return .failure(MCPToolError.code(for: error), "Could not check the message. Retry with the same cursor.") }
    }
}
