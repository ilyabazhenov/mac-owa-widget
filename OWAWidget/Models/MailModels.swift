import Foundation
import UniformTypeIdentifiers

// Mail as the app sees it. Built from OWA JSON responses by `OWAMailParsers`; nothing here is
// ever written to disk (see docs/superpowers/specs/2026-10-17-mail-design.md, "Писем на диске нет").

/// An Exchange item id with the change key that the next modification of it needs.
struct MailItemRef: Hashable, Sendable, Codable {
    let id: String
    let changeKey: String?
}

/// A message to change and what it is: Exchange binds a change by the item type the request names.
struct MailItemTarget: Hashable, Sendable {
    let ref: MailItemRef
    let kind: MailItemKind

    init(_ ref: MailItemRef, kind: MailItemKind) {
        self.ref = ref
        self.kind = kind
    }
}

struct MailAddress: Hashable, Sendable {
    let name: String
    let email: String?

    /// Name for display; the address when the sender has no name.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return email ?? ""
    }
}

enum MailImportance: String, Sendable {
    case low = "Low"
    case normal = "Normal"
    case high = "High"

    init(owaValue: String?) {
        self = MailImportance(rawValue: owaValue ?? "") ?? .normal
    }
}

/// What can be done with a message, from its `ResponseObjects`.
enum MailAction: String, Hashable, Sendable {
    case reply
    case replyAll
    case forward
    case acceptMeeting
    case tentativelyAcceptMeeting
    case declineMeeting

    init?(responseObjectType: String) {
        let name = responseObjectType.components(separatedBy: ":").first ?? responseObjectType
        switch name {
        case "ReplyToItem": self = .reply
        case "ReplyAllToItem": self = .replyAll
        case "ForwardItem": self = .forward
        case "AcceptItem": self = .acceptMeeting
        case "TentativelyAcceptItem": self = .tentativelyAcceptMeeting
        case "DeclineItem": self = .declineMeeting
        default: return nil
        }
    }
}

/// Distinguished names of the system folders this app knows about.
enum MailDistinguishedFolder: String, CaseIterable, Sendable {
    case inbox
    case drafts
    case sentitems
    case deleteditems
    case junkemail
    case archive
    case outbox
    case msgfolderroot
}

struct MailFolder: Identifiable, Hashable, Sendable {
    let id: String
    let distinguishedID: String?
    let displayName: String
    let parentID: String?
    var unreadCount: Int
    var totalCount: Int
    let childFolderCount: Int

    var distinguished: MailDistinguishedFolder? { distinguishedID.flatMap(MailDistinguishedFolder.init(rawValue:)) }
}

/// How a message is wrapped: ordinary mail, a meeting message, or something only OWA can open.
enum MailItemKind: Sendable, Hashable {
    case note
    case meetingRequest
    case meetingResponse
    case meetingCancellation
    /// IRM- or S/MIME-protected: the body is not readable here.
    case protected
    /// An Enterprise Vault shortcut: the body is a stub, the message lives in the archive.
    case archived
    case other(String)

    init(itemClass: String?, hasIrm: Bool = false) {
        let value = itemClass ?? ""
        if hasIrm { self = .protected; return }
        if value.hasPrefix("IPM.Note.EnterpriseVault") { self = .archived; return }
        if value.hasPrefix("IPM.Note.SMIME") || value.hasPrefix("IPM.Note.Microsoft.Rpmsg") { self = .protected; return }
        if value.hasPrefix("IPM.Schedule.Meeting.Request") { self = .meetingRequest; return }
        if value.hasPrefix("IPM.Schedule.Meeting.Canceled") { self = .meetingCancellation; return }
        if value.hasPrefix("IPM.Schedule.Meeting.Resp") { self = .meetingResponse; return }
        if value.isEmpty || value.hasPrefix("IPM.Note") || value.hasPrefix("IPM.Schedule.Meeting.Notification") { self = .note; return }
        self = .other(value)
    }

    var hasReadableBody: Bool {
        switch self {
        case .protected, .archived: false
        default: true
        }
    }

    var isMeetingMessage: Bool {
        switch self {
        case .meetingRequest, .meetingResponse, .meetingCancellation: true
        default: false
        }
    }
}

struct MailConversationSummary: Identifiable, Hashable, Sendable {
    let id: String
    let topic: String
    let senders: [String]
    let recipients: [String]
    let lastDelivery: Date?
    let messageCount: Int
    /// Messages in the whole mailbox, Sent Items included: more than `messageCount` in a folder
    /// means the user has written in this conversation.
    var globalMessageCount: Int = 0
    let unreadCount: Int
    let hasAttachments: Bool
    let importance: MailImportance
    /// Written by the sender: untrusted.
    let preview: String
    let itemRefs: [MailItemRef]
    let categories: [String]
    let isFlagged: Bool
    let isProtected: Bool
    let instanceKey: String?
    /// Where the conversation lives, for search results that span folders.
    let parentFolderID: String?
    /// The sender's address when the server gives it (search results do, folder lists do not).
    var senderEmail: String? = nil
    /// Message classes in the conversation (`IPM.Note`, `IPM.Schedule.Meeting.Request`, ...).
    var itemClasses: [String] = []
    /// The preview opened with the organization's "external sender" warning (stripped from it).
    var hasExternalBanner = false
    /// The row is one message (the list shows messages, not conversations): `id` is the
    /// message's id, and `messageConversationID` its conversation.
    var isSingleMessage = false
    var messageConversationID: String?
    /// Pinned to the top of the folder in OWA.
    var isPinned = false

    /// The conversation the row belongs to: what the unread check and the thread cache know it by.
    var conversationKey: String { isSingleMessage ? (messageConversationID ?? id) : id }

    /// Whether the row stands for `message`: its own row in a list of messages, its
    /// conversation's row in a list of conversations.
    func holds(_ message: MailMessage) -> Bool {
        isSingleMessage ? id == message.ref.id : id == message.conversationID
    }

    var isMeetingRequest: Bool { itemClasses.contains { $0.hasPrefix("IPM.Schedule.Meeting.Request") } }
    var isMeetingCancellation: Bool { itemClasses.contains { $0.hasPrefix("IPM.Schedule.Meeting.Canceled") } }
    /// What the row tags the conversation with: a cancellation outweighs the invitation and the
    /// answers to it, and an answer the invitation it answers.
    var meetingStatus: MailMeetingStatus? {
        if isMeetingCancellation { return .cancelled }
        if let meetingResponse { return .response(meetingResponse) }
        return isMeetingRequest ? .invitation : nil
    }

    /// The answer the conversation's meeting responses carry, when they agree. A response that
    /// lands in the invitation's conversation keeps its topic, so "Accepted:" is not in it.
    var meetingResponse: MeetingResponseType? {
        let answers = Set(itemClasses.compactMap(MailMeetingInfo.response(itemClass:)))
        return answers.count == 1 ? answers.first : nil
    }

    /// What every message of the conversation is, when one kind covers them all (as far as
    /// changing them goes); `nil` when an invitation and replies to it share the thread.
    var uniformItemKind: MailItemKind? {
        let kinds = itemClasses.map { MailItemKind(itemClass: $0) }
        guard let first = kinds.first else { return .note }
        return kinds.allSatisfy { $0.isMeetingMessage == first.isMeetingMessage } ? first : nil
    }

    var isUnread: Bool { unreadCount > 0 }
    /// The user has written in this conversation (a reply sits in Sent Items).
    var userHasReplied: Bool { globalMessageCount > messageCount }
    var primarySender: String { senders.first ?? "" }
    var isAutomated: Bool { MailSenderClassifier.isAutomated(name: primarySender, email: senderEmail) }

    func with(unreadCount: Int? = nil, isFlagged: Bool? = nil) -> MailConversationSummary {
        var copy = MailConversationSummary(
            id: id, topic: topic, senders: senders, recipients: recipients, lastDelivery: lastDelivery,
            messageCount: messageCount, globalMessageCount: globalMessageCount, unreadCount: unreadCount ?? self.unreadCount,
            hasAttachments: hasAttachments, importance: importance, preview: preview, itemRefs: itemRefs, categories: categories,
            isFlagged: isFlagged ?? self.isFlagged, isProtected: isProtected, instanceKey: instanceKey, parentFolderID: parentFolderID
        )
        copy.senderEmail = senderEmail
        copy.itemClasses = itemClasses
        copy.hasExternalBanner = hasExternalBanner
        copy.isSingleMessage = isSingleMessage
        copy.messageConversationID = messageConversationID
        copy.isPinned = isPinned
        return copy
    }
}

/// OWA's "Pin": it moves the item's renew time far into the future, which is what keeps it atop a
/// list sorted by `LastDeliveryOrRenewTime`. A renew time in the past is a snoozed item that came
/// back, not a pin; a day's margin keeps a skewed clock from pinning anything.
enum MailPinning {
    static func isPinned(renew: Date?, now: Date = Date()) -> Bool {
        guard let renew else { return false }
        return renew > now.addingTimeInterval(86_400)
    }
}

/// Tells mail from people apart from mail sent by systems (CI, trackers, monitoring, bulk
/// senders). A heuristic over the name and address only: no content is read.
/// The warning transport rules put at the top of mail from outside the organization. In a
/// preview it hides the actual text, so it is cut out and shown as an "external" tag instead.
enum MailExternalBanner {
    private static let patterns = [
        "^Внешний отправитель!?\\s*Будьте осторожны с вложениями и ссылками[.!]?",
        "^\\[(EXTERNAL|ВНЕШНИЙ|ВНЕШНЕЕ)\\]",
    ]

    static func strip(_ text: String) -> (text: String, found: Bool) {
        // The warning sign comes as "⚠" or the emoji "⚠️" (one grapheme a regex class misses).
        let head = String(text.drop { $0.isWhitespace || $0.unicodeScalars.first?.value == 0x26A0 })
        for pattern in patterns {
            if let range = head.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                var rest = String(head[range.upperBound...])
                rest = rest.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
                return (rest.trimmingCharacters(in: .whitespacesAndNewlines), true)
            }
        }
        return (text, false)
    }
}

enum MailSenderClassifier {
    static let automatedNameWords = [
        "bitbucket", "jira", "jenkins", "confluence", "gitlab", "github", "grafana", "prometheus", "alertmanager",
        "sentry", "teamcity", "sonar", "nexus", "kibana", "zabbix", "pagerduty", "opsgenie", "servicenow",
        "noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "notification", "notifications", "mailer",
        "daemon", "robot", "bot", "alert", "alerts", "monitoring", "system", "info", "news", "newsletter", "digest",
        "postmaster", "support", "helpdesk", "service", "сервис", "робот", "рассылка", "уведомлен", "оповещен",
    ]

    static func isAutomated(name: String, email: String?) -> Bool {
        let candidates = [name, email ?? ""].map { $0.lowercased() }.filter { !$0.isEmpty }
        // A display name that is an address, or a system account name: nobody types those for a person.
        if name.contains("@") || name.lowercased().hasPrefix("etl") { return true }
        for text in candidates {
            let local = text.split(separator: "@").first.map(String.init) ?? text
            let words = local.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            for word in automatedNameWords where words.contains(word) || (word.count > 6 && local.contains(word)) {
                return true
            }
        }
        // People in an address book have a first and a last name. A one-word name ("Appsec",
        // "Контур.Толк", "HR-команда") or one with a word in capitals ("Informatica PROD ETL") is a
        // system, a team box or a product far more often than a person.
        let parts = name.split(whereSeparator: \.isWhitespace)
        if parts.count == 1 { return true }
        if parts.contains(where: { word in
            word.count >= 2 && word.allSatisfy { $0.isLetter && $0.isUppercase }
        }) {
            return true
        }
        return false
    }
}

/// An attachment of an email or a meeting: Exchange describes and gives out both the same way.
struct MailAttachmentInfo: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let name: String
    let contentType: String
    let size: Int
    let isInline: Bool
    let contentID: String?
    /// An attached message (`ItemAttachment`): opened in OWA, not here.
    let isItemAttachment: Bool

    /// A sender's file name as it is shown and saved: without characters that draw nothing or
    /// reorder the rest (`Invoice`, U+202E, `fdp.app` is drawn as `Invoiceppa.pdf`), and with line breaks
    /// and runs of spaces, which push the extension out of sight, as one space.
    static func readableName(_ name: String) -> String {
        let scalars = Array(name.unicodeScalars)
        let hidden = MCPMeetingTextPolicy.hiddenCharacters(scalars)
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let isBlank = scalar.properties.isWhitespace || scalar.properties.generalCategory == .control || scalar.value == 0x2800
            if isBlank {
                if let last = result.last, last != " " { result.append(" ") }
            } else if !hidden.contains(index) {
                result.append(scalar)
            }
        }
        if result.last == " " { result.removeLast() }
        return String(result)
    }
}

enum MailMeetingStatus: Hashable, Sendable {
    case invitation
    case response(MeetingResponseType)
    case cancelled
}

struct MailMeetingInfo: Hashable, Sendable {
    let start: Date?
    let end: Date?
    let location: String?
    let associatedCalendarItemID: String?
    /// What an attendee answered, for a meeting response: its body is usually empty, and OWA
    /// shows "X accepted this event" from the message class alone.
    var response: MeetingResponseType? = nil

    /// `IPM.Schedule.Meeting.Resp.Pos` / `.Tent` / `.Neg`.
    static func response(itemClass: String?) -> MeetingResponseType? {
        guard let value = itemClass, value.hasPrefix("IPM.Schedule.Meeting.Resp.") else { return nil }
        let suffix = value.dropFirst("IPM.Schedule.Meeting.Resp.".count)
        if suffix.hasPrefix("Pos") { return .accepted }
        if suffix.hasPrefix("Tent") { return .tentative }
        if suffix.hasPrefix("Neg") { return .declined }
        return nil
    }
}

struct MailMessage: Identifiable, Hashable, Sendable {
    let ref: MailItemRef
    var id: String { ref.id }
    let conversationID: String?
    let parentFolderID: String?
    let kind: MailItemKind
    let subject: String
    let from: MailAddress?
    let to: [MailAddress]
    let cc: [MailAddress]
    let bcc: [MailAddress]
    /// Recipients the server left out (`MaximumRecipientsToReturn`).
    let hiddenRecipientCount: Int
    let received: Date?
    let sent: Date?
    let isRead: Bool
    let isDraft: Bool
    let importance: MailImportance
    /// Server-filtered HTML: `UniqueBody` in a thread, `NormalizedBody` for a single message.
    let bodyHTML: String?
    let preview: String
    let attachments: [MailAttachmentInfo]
    let categories: [String]
    let isFlagged: Bool
    let actions: Set<MailAction>
    let meeting: MailMeetingInfo?
    let internetMessageID: String?
    /// Who actually sent the message when it differs from `from`: a delegate sending on the
    /// owner's behalf, or an attendee forwarding the organizer's invitation. OWA shows it as
    /// "Sender on behalf of From".
    var sender: MailAddress? = nil

    var visibleAttachments: [MailAttachmentInfo] { attachments.filter { !$0.isInline } }

    func with(ref: MailItemRef? = nil, isRead: Bool? = nil, categories: [String]? = nil, isFlagged: Bool? = nil) -> MailMessage {
        MailMessage(
            ref: ref ?? self.ref, conversationID: conversationID, parentFolderID: parentFolderID, kind: kind,
            subject: subject, from: from, to: to, cc: cc, bcc: bcc, hiddenRecipientCount: hiddenRecipientCount,
            received: received, sent: sent, isRead: isRead ?? self.isRead, isDraft: isDraft, importance: importance,
            bodyHTML: bodyHTML, preview: preview, attachments: attachments, categories: categories ?? self.categories,
            isFlagged: isFlagged ?? self.isFlagged, actions: actions, meeting: meeting, internetMessageID: internetMessageID,
            sender: sender
        )
    }
}

struct MailThread: Identifiable, Hashable, Sendable {
    let id: String
    /// Newest first.
    let messages: [MailMessage]
    let totalMessageCount: Int

    var topic: String { messages.last?.subject ?? messages.first?.subject ?? "" }

    /// Whether the history `message` quotes lies outside this thread, so its own text
    /// (`UniqueBody`, which Exchange cuts the quote from) would hide it for good: the oldest
    /// message of a thread loaded whole. A forward quotes a message that never was in the
    /// mailbox, and Exchange cuts its "From: … Sent: …" part with the pictures in it.
    func lacksQuotedHistory(of message: MailMessage) -> Bool {
        message.kind.hasReadableBody && messages.count >= totalMessageCount && messages.last?.id == message.id
    }
}

extension MailMessage {
    /// Previews this long may have been cut by their length (Exchange keeps about 255 characters).
    static let previewLengthLimit = 200

    /// Whether `text` — the plain text of a conversation's copy of a message, which Exchange cut
    /// the quote from — is all the message has, judged by its preview, the start of the whole
    /// text. A text shorter than the preview lost something; a preview long enough to have been
    /// cut says nothing of the rest, and neither does a missing one.
    static func textIsWhole(_ text: String, preview: String) -> Bool {
        let preview = collapsingWhitespace(preview)
        guard !preview.isEmpty, preview.count < previewLengthLimit else { return false }
        // A few characters of leeway: the preview and the reader's text turn markup into text
        // their own ways. What a forward loses ("From: … Sent: …") is longer than that.
        return collapsingWhitespace(text).count + 10 >= preview.count
    }

    private static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Paging position for folder lists: the first page, or everything after a known item.
enum MailListCursor: Hashable, Sendable {
    case first
    case after(instanceKey: String)
}

struct MailConversationPage: Sendable {
    let conversations: [MailConversationSummary]
    let totalInView: Int?
    /// `nil` when the folder has nothing more.
    let nextCursor: MailListCursor?

    /// The page without the conversation it was asked after: Exchange's `SeekToConditionPageView`
    /// starts the page with the anchor itself, which the previous page already ended with.
    func droppingAnchor(of cursor: MailListCursor) -> MailConversationPage {
        guard let kept = MailListCursor.droppingAnchor(conversations, of: cursor, key: \.instanceKey) else { return self }
        return MailConversationPage(conversations: kept, totalInView: totalInView, nextCursor: kept.isEmpty && nextCursor == cursor ? nil : nextCursor)
    }
}

extension MailListCursor {
    /// `rows` without a leading anchor of `cursor`; `nil` when there is none to drop.
    static func droppingAnchor<Row>(_ rows: [Row], of cursor: MailListCursor, key: (Row) -> String?) -> [Row]? {
        guard case .after(let anchor) = cursor, let first = rows.first, key(first) == anchor else { return nil }
        return Array(rows.dropFirst())
    }
}

/// One message in a folder list (`FindItem`), used for "mail in a period" in MCP.
struct MailListItem: Identifiable, Hashable, Sendable {
    let ref: MailItemRef
    var id: String { ref.id }
    let conversationID: String?
    let subject: String
    let from: MailAddress?
    let displayTo: String
    let received: Date?
    let isRead: Bool
    let hasAttachments: Bool
    let importance: MailImportance
    let preview: String
    let instanceKey: String?
    var kind: MailItemKind = .note
    var itemClass: String?
    var categories: [String] = []
    var isFlagged = false
    var isProtected = false
    var parentFolderID: String?
    /// The preview opened with the organization's "external sender" warning (stripped from it).
    var hasExternalBanner = false
    /// Pinned to the top of the folder in OWA.
    var isPinned = false

    /// The message as a row of a list that shows messages, not conversations: a conversation of
    /// one, under the message's own id.
    var asListRow: MailConversationSummary {
        var row = MailConversationSummary(
            id: ref.id,
            topic: subject,
            senders: from.map { [$0.displayName] } ?? [],
            recipients: displayTo.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            lastDelivery: received,
            messageCount: 1,
            globalMessageCount: 1,
            unreadCount: isRead ? 0 : 1,
            hasAttachments: hasAttachments,
            importance: importance,
            preview: preview,
            itemRefs: [ref],
            categories: categories,
            isFlagged: isFlagged,
            isProtected: isProtected,
            instanceKey: instanceKey,
            parentFolderID: parentFolderID
        )
        row.senderEmail = from?.email
        row.itemClasses = itemClass.map { [$0] } ?? []
        row.hasExternalBanner = hasExternalBanner
        row.messageConversationID = conversationID
        row.isPinned = isPinned
        row.isSingleMessage = true
        return row
    }
}

/// A batch of conversations the window lists or acts on together.
enum MailListMode: String, CaseIterable, Identifiable, Sendable {
    case all
    case unread

    var id: String { rawValue }
    var serverFilter: MailListFilter { self == .unread ? .unread : .all }
}

struct MailItemPage: Sendable {
    let items: [MailListItem]
    let totalInView: Int?
    let nextCursor: MailListCursor?

    /// The page without the message it was asked after (see `MailConversationPage.droppingAnchor`).
    func droppingAnchor(of cursor: MailListCursor) -> MailItemPage {
        guard let kept = MailListCursor.droppingAnchor(items, of: cursor, key: \.instanceKey) else { return self }
        return MailItemPage(items: kept, totalInView: totalInView, nextCursor: kept.isEmpty && nextCursor == cursor ? nil : nextCursor)
    }
}

enum MailListFilter: String, Sendable {
    case all = "All"
    case unread = "Unread"
}

enum MailSearchScope: Hashable, Sendable {
    case mailbox
    case distinguished(MailDistinguishedFolder)
    case folder(id: String)
}

struct MailSearchQuery: Hashable, Sendable {
    var text: String
    var scope: MailSearchScope = .mailbox
    /// SMTP addresses: messages from any of them.
    var from: [String] = []
    var hasAttachments: Bool?
    /// First and last day, inclusive, as dates in the display time zone.
    var receivedFrom: Date?
    var receivedTo: Date?
    /// A server folder refiner (`FolderRefinerId`) taken from an earlier answer.
    var folderRefinerID: String?
    /// Results as messages, not conversations (the user turned grouping off).
    var asMessages = false

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && from.isEmpty && hasAttachments == nil
            && receivedFrom == nil && receivedTo == nil && folderRefinerID == nil
    }
}

/// A suggestion the server returns with search results: narrow by a sender, a folder or attachments.
enum MailSearchRefiner: Hashable, Sendable {
    case sender(name: String, email: String, count: Int)
    case folder(refinerID: String, folderID: String?, count: Int)
    case attachments(has: Bool, count: Int)
}

struct MailSearchPage: Sendable {
    let conversations: [MailConversationSummary]
    let moreAvailable: Bool
    let searchTerms: [String]
    let refiners: [MailSearchRefiner]
    let offset: Int
    /// The search session the page came from. Exchange hands filters it counted in the
    /// background to any later request of that session, whichever query that request has, so
    /// filters count only from the session the search itself started.
    var sessionID: String?
}

/// What `UpdateItem` changes on a message.
enum MailItemUpdate: Sendable, Equatable {
    case isRead(Bool)
    case categories([String])
    case flag(MailFlagStatus)
}

enum MailFlagStatus: String, Sendable {
    case notFlagged = "NotFlagged"
    case flagged = "Flagged"
    case complete = "Complete"
}

enum MailBodyFormat: String, Sendable {
    case html = "HTML"
    case text = "Text"
}

/// An outgoing message as the user (or the confirmation panel) approved it.
struct MailOutgoing: Sendable, Equatable {
    enum Kind: String, Sendable, Equatable {
        case new
        case reply
        case replyAll
        case forward
    }

    var kind: Kind
    /// The message replied to or forwarded. `nil` for a new message.
    var reference: MailItemRef?
    var to: [String]
    var cc: [String]
    var subject: String
    /// The text typed by the user. Each U+FFFC marks where the
    /// next of `inlineImages` goes, as in the editor's text.
    var body: RichText
    var formattedBody: MCPMailHTML? = nil
    var bodyFormat: MailBodyFormat = .html
    var signature: MCPMailHTML? = nil
    /// `false` keeps it in Drafts instead of sending.
    var send: Bool = true
    /// Pictures pasted into the text, in order: inline attachments referenced by `cid:`.
    var inlineImages: [MailInlineImage] = []
    /// Files attached to the message, in order.
    var attachments: [MailOutgoingFile] = []
    /// For a forward: attachments of the original the user took off. Exchange copies every one
    /// onto the forward's draft, with new ids, so they are matched by name, size and order.
    var removedOriginalAttachments: [MailAttachmentInfo] = []

    /// The user's server takes 50 MB per message, counted after base64 (×4/3): files and
    /// pictures together get 36 MB, the rest is room for the text and the quoted history.
    /// Decimal, as the sizes are shown.
    static let maxAttachmentBytes = 36_000_000

    /// One file is one request, and the server limits a request too: it took a 25 MB file and
    /// refused a 30 MB one ("Maximum request length exceeded", 2026-12-21).
    static let maxFileBytes = 25_000_000

    /// Files and pictures together, as they count against `maxAttachmentBytes`.
    var attachmentBytes: Int {
        inlineImages.reduce(0) { $0 + $1.data.count } + attachments.reduce(0) { $0 + $1.data.count }
    }

    /// Saved first and sent from the draft: a reply or a forward cannot carry attachments in
    /// `CreateItem` itself.
    var needsDraftFirst: Bool {
        !inlineImages.isEmpty || !attachments.isEmpty || !removedOriginalAttachments.isEmpty
    }
}

/// A file attached to an outgoing message.
struct MailOutgoingFile: Sendable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let contentType: String
    let data: Data

    init(id: UUID = UUID(), name: String, contentType: String, data: Data) {
        self.id = id
        self.name = name
        self.contentType = contentType
        self.data = data
    }

    /// The type for a file name, `application/octet-stream` when unknown.
    static func contentType(forName name: String) -> String {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), let mime = type.preferredMIMEType else {
            return "application/octet-stream"
        }
        return mime
    }
}

/// A picture pasted into an outgoing message.
struct MailInlineImage: Sendable, Equatable {
    /// Marks where a picture sits in `MailOutgoing.body`, as in an attributed string's text.
    static let placeholder: Character = "\u{FFFC}"
    /// Exchange's usual limit on a whole message is 10 MB after base64 (×4/3), with room for
    /// the text and the quoted history.
    static let maxTotalBytes = 6 * 1024 * 1024

    let contentID: String
    let name: String
    let contentType: String
    let data: Data

    init(contentID: String = UUID().uuidString.lowercased() + "@owawidget", name: String, contentType: String, data: Data) {
        self.contentID = contentID
        self.name = name
        self.contentType = contentType
        self.data = data
    }
}

/// An email saved as a draft and read back from Exchange: who it will really go to.
///
/// For a reply Exchange works the recipients out itself (the original's Reply-To, everyone on a
/// reply-all) and may add them to the ones asked for. Sending the draft only after reading it
/// back means what the user approves is exactly what goes out.
struct MailPreparedSend: Sendable, Equatable {
    let draft: MailItemRef
    let outgoing: MailOutgoing
    let to: [MailAddress]
    let cc: [MailAddress]
    let bcc: [MailAddress]
    let attachments: [MailAttachmentInfo]

    var recipients: [MailAddress] { to + cc + bcc }

    /// Recipients the server put on the draft beyond the ones asked for. One without an address
    /// counts too: what cannot be matched cannot be taken as approved.
    var addedRecipients: [MailAddress] {
        let requested = Set((outgoing.to + outgoing.cc).map { $0.lowercased() })
        return recipients.filter { address in
            guard let email = address.email?.lowercased() else { return true }
            return !requested.contains(email)
        }
    }

    /// Recipients asked for that the server left off.
    var droppedRecipients: [String] {
        let present = Set(recipients.compactMap { $0.email?.lowercased() })
        return (outgoing.to + outgoing.cc).filter { !present.contains($0.lowercased()) }
    }

    /// Exchange's list is exactly the one asked for.
    var matchesRequest: Bool { addedRecipients.isEmpty && droppedRecipients.isEmpty }

    /// Reads a review draft into what will be sent; refuses a list the server cut short.
    static func make(draft message: MailMessage, outgoing: MailOutgoing) throws -> MailPreparedSend {
        guard message.hiddenRecipientCount == 0 else { throw MailError.recipientsUnverified }
        return MailPreparedSend(
            draft: message.ref, outgoing: outgoing,
            to: message.to, cc: message.cc, bcc: message.bcc,
            attachments: message.attachments
        )
    }
}

enum MailError: LocalizedError, Equatable {
    case notSupported
    case notFound
    case blocked(String)
    case serverError(String)
    case tooLarge(Int)
    /// The server refused the message as too big (HTTP 413, "Maximum request length exceeded",
    /// `ErrorMessageSizeExceeded`).
    case messageTooLarge
    /// The connection broke while Exchange had the send request: it may have gone out.
    case sendUncertain
    /// The server would not list every recipient of the draft, so it cannot be shown in full.
    case recipientsUnverified
    /// A file the user took off a forward was not found among the draft's attachments, so it could
    /// not be removed: the message must not go out with it.
    case removedAttachmentNotFound

    var errorDescription: String? {
        switch self {
        case .sendUncertain: "The connection broke while sending: the email may have gone out. Check Sent Items before sending again."
        case .recipientsUnverified: "Exchange did not list every recipient of this email, so it was not sent. Open it in OWA to check the recipients."
        case .removedAttachmentNotFound: "A file you removed could not be found in the forwarded email, so nothing was sent: the file would have gone out. Restore it, or forward the email from OWA."
        case .notSupported: "Mail is not available for this account"
        case .notFound: "The message was not found. It may have been moved or deleted."
        case .blocked(let reason): reason
        case .serverError(let code): "Exchange error: \(code)"
        case .tooLarge(let size): "The attachment is too large (\(size) bytes)"
        case .messageTooLarge: "The email is larger than the server allows. Remove some attachments and try again."
        }
    }
}
