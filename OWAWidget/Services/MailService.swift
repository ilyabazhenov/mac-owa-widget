import Combine
import Foundation
import UserNotifications
import os.log

/// What `MailService` needs from the rest of the app: the accounts with mail, their providers
/// and the shared circuit breaker. `CalendarService` is the real one; tests pass a fake.
@MainActor
protocol MailBackend: AnyObject {
    var mailAccounts: [CalendarAccount] { get }
    func mailProvider(accountID: UUID) -> (any MailProvider)?
    /// True while sync is suspended pending the user (wrong password, untrusted certificate):
    /// mail makes no requests then, or it would walk the account into an AD lockout.
    var isMailBlocked: Bool { get }
    func reportMailFailure(_ error: Error, context: String)
    /// The user's own address in that account, looked up in the address book.
    func ownMailAddress(accountID: UUID) async -> String?
    /// The Exchange address book, for recipient suggestions.
    func findMailPeople(query: String, accountID: UUID) async throws -> [ResolvedAttendee]
    /// Answers a meeting request found in mail through the calendar; `false` when that meeting is
    /// not in the synced calendar (outside the window, or already gone).
    func respondToMailMeeting(calendarItemID: String, action: MeetingResponseAction) async throws -> Bool
    /// The response already given to that meeting, when the calendar knows it.
    func mailMeetingResponse(calendarItemID: String) -> MeetingResponseType?
    /// The organizer has since cancelled that meeting: its invitation can no longer be answered.
    func mailMeetingIsCancelled(calendarItemID: String) -> Bool
    /// Lowercased names of the people the user deals with now: today's meeting participants and
    /// watched colleagues. Mail from them counts as important.
    var mailVIPNames: Set<String> { get }
    /// When the synced calendar has a meeting with this title (an invitation in the list says
    /// nothing about its time): the upcoming one first.
    func mailMeetingInterval(topic: String) -> DateInterval?
}

extension MailBackend {
    func mailMeetingInterval(topic: String) -> DateInterval? { nil }
    func mailMeetingIsCancelled(calendarItemID: String) -> Bool { false }
}

extension CalendarService: MailBackend {
    var isMailBlocked: Bool { syncStatus.blocksSync }

    func reportMailFailure(_ error: Error, context: String) {
        reportExternalRequestFailure(error, context: context)
    }

    func ownMailAddress(accountID: UUID) async -> String? {
        guard !syncStatus.blocksSync else { return nil }
        return try? await ownEmail(accountID: accountID)
    }

    func findMailPeople(query: String, accountID: UUID) async throws -> [ResolvedAttendee] {
        guard !syncStatus.blocksSync else { return [] }
        return try await findPeople(query: query, accountID: accountID)
    }

    func respondToMailMeeting(calendarItemID: String, action: MeetingResponseAction) async throws -> Bool {
        guard let event = events.first(where: { $0.id == calendarItemID }) else { return false }
        try await respondToMeeting(event, action: action)
        return true
    }

    func mailMeetingResponse(calendarItemID: String) -> MeetingResponseType? {
        events.first { $0.id == calendarItemID }?.responseType
    }

    func mailMeetingIsCancelled(calendarItemID: String) -> Bool {
        events.first { $0.id == calendarItemID }?.isCancelled ?? false
    }

    var mailVIPNames: Set<String> {
        let calendar = AppTimeZone.calendar
        let now = Date()
        var names = Set<String>()
        for event in events where calendar.isDate(event.startDate, inSameDayAs: now) && !event.isAllDay {
            if let organizer = event.organizer { names.insert(MailVIP.normalized(organizer)) }
            for attendee in event.attendees { names.insert(MailVIP.normalized(attendee)) }
        }
        for colleague in WatchedColleaguesStore.load() { names.insert(MailVIP.normalized(colleague.displayName)) }
        names.remove("")
        return names
    }

    func mailMeetingInterval(topic: String) -> DateInterval? {
        let wanted = MailVIP.normalized(topic)
        guard !wanted.isEmpty else { return nil }
        let matches = events.filter { MailVIP.normalized($0.title) == wanted && !$0.isAllDay && $0.endDate > $0.startDate }
        let now = Date()
        let event = matches.filter { $0.endDate > now }.min { $0.startDate < $1.startDate } ?? matches.max { $0.startDate < $1.startDate }
        return event.map { DateInterval(start: $0.startDate, end: $0.endDate) }
    }
}

enum MailVIP {
    static func normalized(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Matches "Иванов Пётр" against "Пётр Иванов" too: same words in any order.
    static func matches(_ sender: String, in names: Set<String>) -> Bool {
        let normalized = normalized(sender)
        guard !normalized.isEmpty else { return false }
        if names.contains(normalized) { return true }
        let words = Set(normalized.split(separator: " "))
        guard words.count >= 2 else { return false }
        // A sender shown as "Иванов Пётр Сергеевич" is the colleague saved as "Пётр Иванов".
        return names.contains { name in
            let other = Set(name.split(separator: " "))
            return other.count >= 2 && (other.isSubset(of: words) || words.isSubset(of: other))
        }
    }
}

/// Cancelled requests (a view went away, the user moved on) are not failures to report.
enum MailCancellation {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }
}

/// A request to show a conversation in the mail window (from the popover or a notification).
struct MailOpenRequest: Equatable {
    let conversationID: String
    /// The folder to show around it (the inbox panel's), when not the window's own.
    var folder: MailFolderRef? = nil
    /// A link to one message (`owawidget://message`): its conversation opens with this message
    /// unfolded and scrolled to. `conversationID` is then empty: the window looks it up.
    var messageID: String? = nil
    /// Shown in the window instead of opening anything: a link it could not follow.
    var notice: MailListNotice? = nil
    /// An explicit mailbox search from the palette, using the mail window's own search session.
    var searchText: String? = nil
    let token = UUID()
}

/// A settings row keeps its UUID when its Exchange login or server changes.
struct MailboxIdentity: Hashable, Sendable {
    let id: UUID
    private let binding: String

    @MainActor init(_ account: CalendarAccount) {
        id = account.id
        binding = CalendarService.credentialBinding(of: account) ?? "\(account.serverURL)|\(account.email)"
    }
}

/// What the compose window starts from.
struct MailComposeRequest: Identifiable, Equatable {
    let id = UUID()
    var kind: MailOutgoing.Kind
    var original: MailMessage?
    var to: [String]
    var cc: [String]
    var subject: String
    var body: String
    /// The original as the reader shows it (`MailHTMLDocument.document`), for a reply or a
    /// forward opened from the mail window; `nil` shows its preview text instead.
    var originalDocument: String? = nil
    /// Files to attach as the window opens: an assistant's email handed over to finish here.
    /// Files on disk, not bytes: the request is compared whole.
    var attachmentFiles: [URL] = []
    /// Bind the editor before SwiftUI creates the window, including MCP hand-offs.
    var mailbox: MailboxIdentity?

    /// A new message from a `mailto:` link (RFC 6068): the addresses before `?`, then `to`, `cc`,
    /// `subject` and `body` from the query. Approval portals put the request's number in the
    /// subject or the body, so neither may be lost. `+` stays a plus (RFC 6068), and `bcc` is
    /// dropped: the compose window has no hidden copy, and putting it in `cc` would show it.
    static func mailto(_ url: URL) -> MailComposeRequest? {
        let text = url.absoluteString
        guard text.lowercased().hasPrefix("mailto:") else { return nil }
        let rest = text.dropFirst("mailto:".count)
        let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var to = addresses(parts.first.map(String.init) ?? "")
        var cc: [String] = []
        var subject = ""
        var body = ""
        for pair in (parts.count > 1 ? parts[1] : "").split(separator: "&") {
            let field = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let value = field.count > 1 ? String(field[1]) : ""
            switch decoded(String(field[0])).lowercased() {
            case "to": to += addresses(value)
            case "cc": cc += addresses(value)
            case "subject" where subject.isEmpty: subject = decoded(value)
            case "body" where body.isEmpty:
                body = decoded(value).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            default: break
            }
        }
        return MailComposeRequest(kind: .new, original: nil, to: unique(to), cc: unique(cc), subject: subject, body: body)
    }

    private static func decoded(_ text: String) -> String {
        text.removingPercentEncoding ?? text
    }

    /// Comma-separated addresses, each possibly written as `Name <address>`.
    private static func addresses(_ encoded: String) -> [String] {
        decoded(encoded).split(separator: ",").compactMap { part in
            var address = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if let open = address.lastIndex(of: "<"), let close = address.lastIndex(of: ">"), open < close {
                address = address[address.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            }
            return address.isEmpty ? nil : address
        }
    }

    private static func unique(_ addresses: [String]) -> [String] {
        var seen = Set<String>()
        return addresses.filter { seen.insert($0.lowercased()).inserted }
    }
}

enum MailLoadState: Equatable {
    case idle
    case loading
    case failed(String)
    case blocked
}

/// What the popover's own view shows of mail: the envelope and whether the inbox panel and the mail
/// strip are there. It changes only when one of these does, so the popover (the whole calendar) is
/// not redrawn for every change in the service: each swipe in the inbox panel used to redraw it
/// four times. The panel, the strip and the envelope's badge observe the service themselves.
@MainActor
final class MailPopoverChrome: ObservableObject {
    struct Value: Equatable {
        var isAvailable = false
        var showsPopoverSection = false
        var accountID: UUID?
    }

    @Published fileprivate(set) var value = Value()
}

/// The app's mail: settings, the periodic unread check, a small in-memory cache of threads and
/// every request the mail window makes. Nothing is written to disk.
@MainActor
final class MailService: ObservableObject {
    static let threadCacheLimit = 100
    /// Messages kept whole for the reader: fewer than threads, a whole text can be long.
    static let wholeMessageCacheLimit = 30
    /// Threads kept after the mail window closes, then dropped.
    static let cacheLingerAfterClose: TimeInterval = 10 * 60
    static let popoverUnreadLimit = 5
    static let inlineImageLimit = 5 * 1024 * 1024
    nonisolated static let notificationIdentifierPrefix = "owawidget-mail."
    static let notificationsPerCheck = 3
    static let bulkPageSize = 50
    static let markAllReadLimit = 1_000
    /// An error for the mail windows, in the user's language. `MailError`'s own texts are English:
    /// AI assistants read them.
    func message(for error: Error) -> String {
        guard let localization, let error = error as? MailError else { return error.localizedDescription }
        switch error {
        case .notSupported: return localization.tr("mail.error.notSupported")
        case .notFound: return localization.tr("mail.error.notFound")
        case .blocked(Self.blockedMessage): return localization.tr("mail.error.blocked")
        case .blocked(let reason): return reason
        case .serverError(let code): return localization.tr("mail.error.server", code)
        case .tooLarge(let size):
            return localization.tr("mail.error.attachmentTooLarge", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        case .messageTooLarge: return localization.tr("mail.error.messageTooLarge")
        case .sendUncertain: return localization.tr("mail.error.sendUncertain")
        case .recipientsUnverified: return localization.tr("mail.error.recipientsUnverified")
        case .removedAttachmentNotFound: return localization.tr("mail.error.removedAttachmentNotFound")
        }
    }

    static let blockedMessage = "Sync is paused until the password or the server certificate is confirmed in OWA Widget; mail makes no requests meanwhile."

    @Published private(set) var settings: MailSettings
    @Published private(set) var folders: [MailFolder] = []
    @Published private(set) var inboxUnreadCount: Int?
    @Published private(set) var latestUnread: [MailConversationSummary] = []
    /// Unread conversations from people (not from systems), from the first unread page.
    @Published private(set) var peopleUnread: [MailConversationSummary] = []
    /// The size of the unread page `peopleUnread` was cut from: the count is "N+" past it.
    @Published private(set) var unreadPageWasFull = false
    /// The folder the panel beside the popover shows (the inbox unless the user picked another),
    /// remembered between launches.
    @Published private(set) var panelFolder: MailFolderRef = .distinguished(.inbox)
    /// That folder's newest conversations, as the folder lists them. Loaded only once the panel
    /// has been shown (`refreshPanelList`).
    @Published private(set) var panelList: [MailConversationSummary] = []
    /// Moves when a row leaves the panel by a swipe or comes back by Undo, and only then: the
    /// panel animates those, while a refresh or the next page lands at once. Animating every
    /// change made SwiftUI diff and animate the whole list under a scroll in flight.
    private(set) var panelRowsRevision = 0
    /// Where the panel's next page starts; `nil` when the folder has nothing more.
    @Published private(set) var panelNextCursor: MailListCursor?
    /// The next page is on its way (scrolling to the bottom asked for it).
    @Published private(set) var isLoadingMorePanelList = false
    /// When the panel's folder last loaded fine: a failed load leaves it, so the next look retries.
    @Published private(set) var panelListLoaded: Date?
    /// The panel has been shown since the account was set up: new mail then refreshes its list
    /// (while the panel stays turned on).
    private var panelWanted = false
    /// Only the newest panel request writes the list: an older one that answers later would put
    /// back an older page.
    private var panelListGeneration = 0
    /// A panel list request is on its way (a folder switch can overlap a refresh).
    @Published private(set) var isLoadingPanelList = false
    private var panelLoadsInFlight = 0 {
        didSet { isLoadingPanelList = panelLoadsInFlight > 0 }
    }
    /// The last request for the panel's folder failed: an empty list is not an empty folder.
    @Published private(set) var panelListFailed = false
    /// That failure was the connection (no VPN, no network), not the server's answer.
    @Published private(set) var panelListFailedOnConnection = false
    /// A request for the panel's folder has come back (fine or not): until then an empty list
    /// means "loading", not "empty folder".
    var panelListAnswered: Bool { panelListLoaded != nil || panelListFailed }
    /// The line at the bottom of the panel after a swipe: "moved to Deleted Items" with Undo, or a
    /// failure. Goes away by itself.
    @Published private(set) var panelNotice: MailListNotice?
    private var panelNoticeTask: Task<Void, Never>?
    static let panelFolderKey = "mailPanelFolder"
    /// The account the remembered folder belongs to: a folder id means nothing in another mailbox.
    static let panelFolderAccountKey = "mailPanelFolderAccount"
    @Published private(set) var lastChecked: Date?
    @Published private(set) var checkState: MailLoadState = .idle
    @Published var openRequest: MailOpenRequest?
    @Published var composeConflict = false
    @Published private(set) var composeRequest: MailComposeRequest?
    /// Every successful change to a message, so open lists can update the row in place.
    @Published private(set) var changeGeneration = 0
    /// The user's own address, once looked up: excluded from reply-all, and its domain tells
    /// external recipients apart.
    @Published private(set) var ownAddress: String?

    private weak var backend: (any MailBackend)?
    private let defaults: UserDefaults
    private let log = Logger(subsystem: "com.owawidget", category: "MailService")
    private var pollTimer: Timer?
    private var threadCache: [String: MailThread] = [:]
    private var threadOrder: [String] = []
    /// Messages read whole for the reader (`GetItem`), by item id, oldest first in `wholeMessageOrder`.
    private var wholeMessageCache: [String: MailMessage] = [:]
    private var wholeMessageOrder: [String] = []
    private var cacheClearTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    let popoverChrome = MailPopoverChrome()
    private var popoverChromeRefreshPending = false
    // Account IDs alone cannot detect A -> B -> A or a credentials rebuild.
    private var mailboxGeneration = 0
    private var isChecking = false
    private var isResolvingOwnAddress = false
    private var lastCountsRefresh: Date?
    private(set) weak var mailWindow: MailWindowModel?
    private(set) var isWindowOpen = false
    private(set) var isPanelReaderOpen = false
    /// The inbox's id, learned from the unread check or the folder list.
    private var inboxFolderID: String?
    /// Unread conversations already seen, so only new ones notify. `nil` until the first check,
    /// which records silently: everything unread at launch would otherwise notify at once.
    private var seenUnreadIDs: Set<String>?
    /// Posts a system notification; replaced in tests. The second argument is the "external"
    /// label when the sender is outside the organization, `nil` otherwise.
    var notifier: (MailConversationSummary, String?) -> Void = { MailService.postNotification($0, externalLabel: $1) }
    /// Inbox counts from every successful check (account, unread, total): the MCP inbox watcher
    /// takes them instead of asking Exchange again.
    var inboxCountsObserver: ((UUID, Int, Int) -> Void)?
    /// For the words notifications carry; set by the app.
    weak var localization: LocalizationService?

    init(backend: (any MailBackend)? = nil, defaults: UserDefaults = .standard) {
        self.backend = backend
        self.defaults = defaults
        self.settings = MailSettings.load(from: defaults)
        self.panelFolder = Self.folderRef(storageValue: defaults.string(forKey: Self.panelFolderKey)) ?? .distinguished(.inbox)
        // `objectWillChange` comes before the change: the popover's part is read once it is made,
        // on the next turn, which also folds a burst of changes into one look.
        objectWillChange
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.schedulePopoverChromeRefresh() }
            }
            .store(in: &cancellables)
        // Each change redraws every view observing the service: a slow turn's log line counts them.
        // Here and not in `attach`, which runs each time the popover opens.
        objectWillChange
            .sink { _ in
                MainActor.assumeIsolated { PerfProbe.mark("mail.change") }
            }
            .store(in: &cancellables)
        refreshPopoverChrome()
    }

    private func schedulePopoverChromeRefresh() {
        guard !popoverChromeRefreshPending else { return }
        popoverChromeRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.refreshPopoverChrome() }
        }
    }

    /// Brings `popoverChrome` up to date; publishes only when something it holds changed.
    private func refreshPopoverChrome() {
        popoverChromeRefreshPending = false
        let value = MailPopoverChrome.Value(isAvailable: isAvailable, showsPopoverSection: showsPopoverSection,
                                           accountID: isAvailable ? account?.id : nil)
        if popoverChrome.value != value { popoverChrome.value = value }
    }

    /// The app's instance, for views outside the mail window's environment (the meeting card).
    private(set) weak static var current: MailService?

    /// Wires the service to the calendar's accounts and providers. Called once at launch.
    func attach(_ calendarService: CalendarService) {
        Self.current = self
        // Whether mail is available depends on the backend's accounts: read once it is set.
        defer { refreshPopoverChrome() }
        guard backend == nil else { return }
        backend = calendarService
        calendarService.$providerGeneration
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.providersChanged() }
            }
            .store(in: &cancellables)
        // An invitation open in the reader drops its answer buttons once the calendar learns the
        // meeting was cancelled. Published only when that set changes, not on every sync.
        calendarService.$events
            .map { Set($0.lazy.filter(\.isCancelled).map(\.id)) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.changeGeneration += 1 }
            }
            .store(in: &cancellables)
        isOffline = calendarService.lastSyncFailedOnConnection
        calendarService.$lastSyncFailedOnConnection
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] offline in
                Task { @MainActor in self?.connectivityChanged(offline: offline) }
            }
            .store(in: &cancellables)
        restartPolling()
    }

    // MARK: - Settings

    func updateSettings(_ change: (inout MailSettings) -> Void) {
        var updated = settings
        change(&updated)
        guard updated != settings else { return }
        let wasEnabled = settings.enabled
        let oldInterval = settings.pollMinutes
        let oldAccount = settings.accountID
        let oldGrouping = settings.groupByConversation
        settings = updated
        updated.save(to: defaults)
        if oldAccount != updated.accountID { providersChanged() }
        if wasEnabled != updated.enabled || oldInterval != updated.pollMinutes { restartPolling() }
        if !updated.enabled { clearState() }
        if oldGrouping != updated.groupByConversation, updated.enabled { groupingChanged() }
    }

    /// The panel's rows are of the other kind now: they go, and the folder is read again.
    private func groupingChanged() {
        panelListGeneration += 1
        panelList = []
        panelNextCursor = nil
        panelListLoaded = nil
        panelListFailed = false
        panelListFailedOnConnection = false
        dismissPanelNotice()
        if panelWanted { Task { await refreshPanelList(minInterval: 0) } }
    }

    var mailAccounts: [CalendarAccount] { backend?.mailAccounts ?? [] }

    /// The account the mail window and the unread check use.
    var account: CalendarAccount? {
        let accounts = mailAccounts
        if let id = settings.accountID, let chosen = accounts.first(where: { $0.id == id }) { return chosen }
        return accounts.first
    }

    var mailbox: MailboxIdentity? { account.map(MailboxIdentity.init) }

    var isAvailable: Bool { settings.enabled && account != nil }

    /// The count for the menu bar label; zero while the badge is off.
    /// The count for the menu bar label; zero while the badge is off. With "people only" it counts
    /// the people's conversations on the first unread page (a robot's 400 messages are not news).
    var menuBarUnreadCount: Int {
        guard isAvailable, settings.menuBarBadgeEnabled else { return 0 }
        return settings.peopleOnly ? peopleUnread.count : (inboxUnreadCount ?? 0)
    }

    /// What the popover lists: people's unread first-class, or every unread conversation.
    var popoverUnread: [MailConversationSummary] {
        Array((settings.peopleOnly ? peopleUnread : latestUnread).prefix(Self.popoverUnreadLimit))
    }

    /// The number the popover strip shows next to "Mail".
    var popoverUnreadCount: Int? {
        settings.peopleOnly ? peopleUnread.count : inboxUnreadCount
    }

    var showsPopoverSection: Bool { isAvailable && settings.popoverSectionEnabled }

    var isBlocked: Bool { backend?.isMailBlocked ?? false }

    /// The calendar's last sync could not reach the server (no VPN, no network), and no mail
    /// request has got through since: background checks and the panel's own loads make no
    /// requests meanwhile, since each would only wait out the timeout. What the user asks for by
    /// hand (refresh, "Retry") still goes out.
    @Published private(set) var isOffline = false

    /// The calendar lost or regained the server. Once it is back, the inbox is checked at once
    /// and a panel left with a failed load reloads, instead of waiting for the next poll.
    func connectivityChanged(offline: Bool) {
        guard offline != isOffline else { return }
        isOffline = offline
        guard !offline, isAvailable else { return }
        Task {
            await checkInbox()
            // Also a panel that skipped its load while offline: it would say "loading" with
            // nothing on its way.
            if panelWanted, panelListFailed || panelListLoaded == nil { await refreshPanelList(minInterval: 0) }
        }
    }

    // MARK: - Unread check

    private func restartPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard settings.enabled else { return }
        let interval = TimeInterval(settings.pollMinutes * 60)
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.checkInbox() }
        }
        Task { await checkInbox() }
    }

    /// Called when the popover opens: a check older than half a minute is refreshed.
    func popoverDidAppear() {
        guard isAvailable else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 30 { return }
        Task { await checkInbox() }
    }

    /// One `GetFolder` for the inbox count, plus the first unread page when the count changed
    /// and the popover shows the list.
    func checkInbox(evenOffline: Bool = false) async {
        guard isAvailable, !isChecking, let account, let provider = backend?.mailProvider(accountID: account.id) else { return }
        guard !isBlocked else {
            checkState = .blocked
            return
        }
        guard evenOffline || !isOffline else { return }
        let generation = mailboxGeneration
        isChecking = true
        defer { if generation == mailboxGeneration { isChecking = false } }
        do {
            let counts = try await provider.mailFolderCounts([.distinguished(.inbox)])
            guard generation == mailboxGeneration, self.account?.id == account.id else { return }
            let unread = counts.first?.unreadCount ?? 0
            if let id = counts.first?.id { inboxFolderID = id }
            if let inbox = counts.first { inboxCountsObserver?(account.id, inbox.unreadCount, inbox.totalCount) }
            let changed = unread != inboxUnreadCount
            inboxUnreadCount = unread
            lastChecked = Date()
            checkState = .idle
            isOffline = false
            if ownAddress == nil { Task { await resolveOwnAddress() } }
            let needsList = settings.popoverSectionEnabled || settings.menuBarBadgeEnabled || settings.notifyMode != .off
            if needsList, changed || (unread > 0 && latestUnread.isEmpty) || seenUnreadIDs == nil {
                if unread == 0 {
                    applyUnreadPage([], full: false)
                } else {
                    let page = try await provider.mailConversations(in: .distinguished(.inbox), cursor: .first, filter: .unread)
                    guard generation == mailboxGeneration, self.account?.id == account.id else { return }
                    applyUnreadPage(page.conversations.filter(\.isUnread), full: page.nextCursor != nil)
                }
            }
            // New mail (or mail read elsewhere): the inbox panel, once it has been shown, follows.
            // With mail kept out of the popover the panel cannot open, so it is not kept fresh.
            if changed, panelWanted, settings.popoverSectionEnabled, PopoverInboxPanelStore.isShown(in: defaults),
               panelFolder == .distinguished(.inbox) {
                await refreshPanelList(minInterval: 0)
            }
        } catch {
            report(error, from: provider, context: "mail.checkInbox")
            guard generation == mailboxGeneration, self.account?.id == account.id else { return }
            checkState = .failed(message(for: error))
        }
    }

    // MARK: - Requests

    /// Runs one operation against the current account's provider, refusing while sync is blocked
    /// and feeding failures into the shared circuit breaker.
    func perform<T: Sendable>(_ context: String, _ operation: @Sendable (any MailProvider) async throws -> T) async throws -> T {
        guard settings.enabled else { throw MailError.notSupported }
        guard let account, let provider = backend?.mailProvider(accountID: account.id) else { throw MailError.notSupported }
        guard !isBlocked else { throw MailError.blocked(Self.blockedMessage) }
        let generation = mailboxGeneration
        do {
            let result = try await operation(provider)
            // Mutation callers must still learn whether a send succeeded.
            guard generation == mailboxGeneration else { return result }
            // The server answered: whatever the calendar last saw, the connection is back.
            isOffline = false
            return result
        } catch {
            report(error, from: provider, context: context)
            throw error
        }
    }

    /// List, reader and bulk-operation results belong to the mailbox that started
    /// them. A stale completion must not populate a cache or start another batch.
    /// The send path separately needs the actual server outcome even after a switch.
    private func performInMailbox<T: Sendable>(
        _ context: String, _ operation: @Sendable (any MailProvider) async throws -> T
    ) async throws -> T {
        let generation = mailboxGeneration
        let owner = mailbox
        do {
            let result = try await perform(context, operation)
            guard generation == mailboxGeneration, owner == mailbox else { throw CancellationError() }
            return result
        } catch {
            guard generation == mailboxGeneration, owner == mailbox else { throw CancellationError() }
            throw error
        }
    }

    /// The first unread page: the popover's lists, and a notification for each new conversation
    /// worth one.
    private func applyUnreadPage(_ conversations: [MailConversationSummary], full: Bool) {
        latestUnread = conversations
        peopleUnread = conversations.filter { !$0.isAutomated }
        unreadPageWasFull = full
        let ids = Set(conversations.map(\.id))
        defer { seenUnreadIDs = (seenUnreadIDs ?? []).union(ids).intersection(ids) }
        guard PresentationPrivacy.current(in: defaults).permitsNotifications, let seen = seenUnreadIDs, settings.notifyMode != .off else { return }
        let vip = settings.notifyMode == .important ? (backend?.mailVIPNames ?? []) : []
        let fresh = conversations.filter { conversation in
            guard !seen.contains(conversation.id) else { return false }
            if settings.notifyMode == .all { return true }
            guard !conversation.isAutomated else { return false }
            return settings.notifyMode == .people || MailVIP.matches(conversation.primarySender, in: vip) || conversation.importance == .high
        }
        for conversation in fresh.prefix(Self.notificationsPerCheck) {
            notifier(conversation, isExternalSender(conversation) ? (localization?.tr("mail.external") ?? "external") : nil)
        }
    }

    nonisolated static func postNotification(_ conversation: MailConversationSummary, externalLabel: String?) {
        let content = UNMutableNotificationContent()
        // The server's own "external sender" warning is cut from previews, so it is said here.
        content.title = externalLabel.map { conversation.primarySender + " · " + $0 } ?? conversation.primarySender
        content.subtitle = conversation.topic
        content.body = String(conversation.preview.prefix(160))
        content.userInfo = ["conversationID": conversation.id]
        content.threadIdentifier = "owawidget-mail"
        let request = UNNotificationRequest(
            identifier: notificationIdentifierPrefix + String(conversation.id.suffix(24)),
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    /// The calendar still uses this session after a UI switch or disabling mail.
    private func report(_ error: Error, from provider: any MailProvider, context: String) {
        guard backend?.mailProvider(accountID: provider.account.id) === provider else { return }
        if MailCancellation.isCancellation(error) { return }
        log.error("\(context, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
        // The case alone (`notFound`, `serverError("ErrorAccessDenied")`, a URLError code):
        // other errors' text may quote the server or the mailbox.
        let kind = (error as? MailError).map { "\($0)" } ?? { let e = error as NSError; return "\(e.domain)#\(e.code)" }()
        DiagnosticLog.event("Mail \(context) failed error=\(kind)")
        backend?.reportMailFailure(error, context: context)
    }

    func loadFolders() async throws {
        let generation = mailboxGeneration
        let loaded = try await perform("mail.folders") { try await $0.mailFolders() }
        guard generation == mailboxGeneration else { throw CancellationError() }
        folders = MailFolderTree.ordered(loaded)
        if let inbox = folders.first(where: { $0.distinguished == .inbox }) {
            inboxFolderID = inbox.id
            inboxUnreadCount = inbox.unreadCount
        }
        // A remembered folder that is gone falls back to the inbox — judged only on a full tree.
        // The GetFolder fallback (sessiondata failed) returns system folders alone, and taking
        // that for "deleted" would throw the user's choice away over one bad request. The full
        // tree has the root and parents; the fallback's folders have no parent at all.
        let isFullTree = folders.contains { $0.distinguished == .msgfolderroot || $0.parentID != nil }
        if case .id(let id) = panelFolder, isFullTree, !folders.contains(where: { $0.id == id }) {
            resetPanelFolder()
        }
    }

    /// Fresh unread and total counts of every known folder in one `GetFolder` (ids only, no
    /// names or tree): the sidebar follows reading and the mail rules file into subfolders.
    /// Calls closer than `minInterval` apart are skipped.
    func refreshFolderCounts(minInterval: TimeInterval = 10) async {
        guard !folders.isEmpty, !isOffline else { return }
        if let last = lastCountsRefresh, Date().timeIntervalSince(last) < minInterval { return }
        let generation = mailboxGeneration
        lastCountsRefresh = Date()
        let refs = folders.filter { $0.distinguished != .msgfolderroot }.map { MailFolderRef.id($0.id) }
        var fresh: [String: MailFolder] = [:]
        do {
            for chunk in refs.chunked(100) {
                let counts = try await perform("mail.folderCounts") { try await $0.mailFolderCounts(chunk) }
                guard generation == mailboxGeneration else { return }
                for folder in counts {
                    fresh[folder.id] = folder
                }
            }
        } catch {
            return  // reported by `perform`; the old counts stay
        }
        folders = folders.map { folder in
            guard let update = fresh[folder.id] else { return folder }
            var copy = folder
            copy.unreadCount = update.unreadCount
            copy.totalCount = update.totalCount
            return copy
        }
        if let inbox = folders.first(where: { $0.distinguished == .inbox }) { inboxUnreadCount = inbox.unreadCount }
    }

    /// The first page of the panel's folder; calls closer than `minInterval` apart are skipped.
    /// While offline only a request the user asked for (`evenOffline`) goes out.
    func refreshPanelList(minInterval: TimeInterval = 30, evenOffline: Bool = false) async {
        panelWanted = true
        guard isAvailable, !isBlocked, evenOffline || !isOffline else { return }
        if let loaded = panelListLoaded, Date().timeIntervalSince(loaded) < minInterval { return }
        // One at a time unless asked for a fresh one (a folder switch, the refresh button).
        if panelLoadsInFlight > 0, minInterval > 0 { return }
        let folder = panelFolder
        panelListGeneration += 1
        let generation = panelListGeneration
        let mailbox = mailboxGeneration
        panelLoadsInFlight += 1
        defer { if mailbox == mailboxGeneration { panelLoadsInFlight -= 1 } }
        do {
            let byConversation = settings.groupByConversation
            let page = try await perform("mail.panelList") {
                try await Self.listPage($0, in: folder, cursor: .first, filter: .all, byConversation: byConversation)
            }
            guard generation == panelListGeneration, folder == panelFolder, byConversation == settings.groupByConversation else { return }
            // Pages scrolled to stay: the rows after the fresh first page's last one are kept
            // (less what moved up into it), and so is the cursor after them. When the first page
            // no longer reaches the old rows (much new mail), there would be a gap: start over.
            let firstIDs = Set(page.conversations.map(\.id))
            let boundary = page.nextCursor == nil ? nil : page.conversations.last.flatMap { last in panelList.firstIndex { $0.id == last.id } }
            let tail = boundary.map { panelList[($0 + 1)...].filter { !firstIDs.contains($0.id) } } ?? []
            if boundary == nil || tail.isEmpty { panelNextCursor = page.nextCursor }
            panelList = page.conversations + tail
            panelListFailed = false
            panelListFailedOnConnection = false
            panelListLoaded = Date()
        } catch {
            // `perform` reported it; the list keeps what it had, and an empty one says why.
            guard generation == panelListGeneration, folder == panelFolder, !MailCancellation.isCancellation(error) else { return }
            panelListFailed = true
            panelListFailedOnConnection = MailConnectivity.isConnectionError(error)
        }
    }

    /// The panel's next page, when the list is scrolled to its end.
    func loadMorePanelList() async {
        guard let cursor = panelNextCursor, !isLoadingMorePanelList, panelLoadsInFlight == 0, isAvailable, !isBlocked, !isOffline else { return }
        let folder = panelFolder
        let generation = panelListGeneration
        let mailbox = mailboxGeneration
        isLoadingMorePanelList = true
        defer { if mailbox == mailboxGeneration { isLoadingMorePanelList = false } }
        do {
            let byConversation = settings.groupByConversation
            let page = try await perform("mail.panelList") {
                try await Self.listPage($0, in: folder, cursor: cursor, filter: .all, byConversation: byConversation)
            }
            // A refresh, a folder switch or the other grouping in the meantime has the list now.
            guard generation == panelListGeneration, folder == panelFolder, cursor == panelNextCursor,
                  byConversation == settings.groupByConversation else { return }
            let known = Set(panelList.map(\.id))
            panelNextCursor = page.nextCursor
            panelList += page.conversations.filter { !known.contains($0.id) }
        } catch {
            // `perform` reported it; the footer stays, so scrolling to it again retries.
        }
    }

    /// Switches the panel to another folder and loads it.
    func selectPanelFolder(_ folder: MailFolderRef) async {
        guard folder != panelFolder else { return }
        panelFolder = folder
        defaults.set(Self.storageValue(folder), forKey: Self.panelFolderKey)
        defaults.set(account?.id.uuidString, forKey: Self.panelFolderAccountKey)
        panelList = []
        panelNextCursor = nil
        panelListLoaded = nil
        panelListFailed = false
        panelListFailedOnConnection = false
        await refreshPanelList(minInterval: 0)
    }

    private func resetPanelFolder() {
        panelFolder = .distinguished(.inbox)
        defaults.removeObject(forKey: Self.panelFolderKey)
        defaults.removeObject(forKey: Self.panelFolderAccountKey)
        panelList = []
        panelNextCursor = nil
        panelListLoaded = nil
        panelListFailed = false
        panelListFailedOnConnection = false
    }

    /// The folder tree for the panel, when the mail window has not loaded it yet.
    func loadFoldersIfNeeded() async {
        guard folders.isEmpty, isAvailable, !isBlocked else { return }
        try? await loadFolders()
    }

    /// Marks everything in the panel's folder read and shows it at once: the rows lose their
    /// unread mark and the folder its count before the fresh counts come back. The counts are
    /// asked for even when marking stopped halfway, so the panel shows what the server has.
    func markPanelFolderRead() async throws {
        let generation = mailboxGeneration
        let folder = panelFolder
        let folderID = panelFolderInfo?.id
        do {
            try await markAllRead(in: folder)
        } catch {
            guard generation == mailboxGeneration else { throw error }
            await refreshFolderCounts(minInterval: 0)
            await checkInbox()
            throw error
        }
        if folder == panelFolder { panelList = panelList.map { $0.with(unreadCount: 0) } }
        if let folderID {
            folders = folders.map { entry in
                guard entry.id == folderID else { return entry }
                var copy = entry
                copy.unreadCount = 0
                return copy
            }
        }
        await refreshFolderCounts(minInterval: 0)
        await checkInbox()
    }

    // MARK: - Panel swipes

    /// A swipe to the left in the panel: the row leaves at once, the conversation goes to Deleted
    /// Items, and the panel offers Undo. A refusal puts the row back where it was.
    func deletePanelConversation(_ conversation: MailConversationSummary) async {
        let generation = mailboxGeneration
        guard let index = panelList.firstIndex(where: { $0.id == conversation.id }) else { return }
        let folder = panelFolder
        let folderID = panelFolderInfo?.id
        panelList.remove(at: index)
        panelRowsRevision += 1
        let unreadDelta = -conversation.unreadCount
        adjustPanelUnread(folder: folder, folderID: folderID, delta: unreadDelta)
        do {
            let deletion = try await delete(conversations: [conversation], from: folder)
            showPanelNotice(.deleted(deletion, positions: [conversation.id: index], folder: folder))
            await refreshFolderCounts(minInterval: 0)
        } catch {
            guard generation == mailboxGeneration else { return }
            if folder == panelFolder, !panelList.contains(where: { $0.id == conversation.id }) {
                panelList.insert(conversation, at: min(index, panelList.count))
                panelRowsRevision += 1
            }
            adjustPanelUnread(folder: folder, folderID: folderID, delta: -unreadDelta)
            if !MailCancellation.isCancellation(error) { showPanelNotice(.failed) }
        }
    }

    /// Puts what the last panel swipe deleted back in its folder and its place in the list. The
    /// list is then read again: the messages came back under new ids.
    func undoPanelDelete() async {
        let generation = mailboxGeneration
        guard case .deleted(let deletion, let positions, let folder)? = panelNotice, deletion.canUndo else { return }
        dismissPanelNotice()
        let restored = deletion.conversations.filter { conversation in !panelList.contains { $0.id == conversation.id } }
        if folder == panelFolder {
            for conversation in restored.sorted(by: { (positions[$0.id] ?? 0) < (positions[$1.id] ?? 0) }) {
                panelList.insert(conversation, at: min(positions[conversation.id] ?? 0, panelList.count))
            }
            panelRowsRevision += 1
        }
        do {
            try await restore(deletion)
        } catch {
            guard generation == mailboxGeneration else { return }
            let ids = Set(restored.map(\.id))
            if folder == panelFolder {
                panelList.removeAll { ids.contains($0.id) }
                panelRowsRevision += 1
            }
            if !MailCancellation.isCancellation(error) { showPanelNotice(.undoFailed) }
            return
        }
        await refreshPanelList(minInterval: 0)
        await refreshFolderCounts(minInterval: 0)
        await checkInbox()
    }

    /// A swipe to the right in the panel: an unread conversation is marked read, a read one
    /// unread. Shown at once, put back if the server refuses.
    func togglePanelRead(_ conversation: MailConversationSummary) async {
        let generation = mailboxGeneration
        guard let current = panelList.first(where: { $0.id == conversation.id }) else { return }
        let isRead = current.isUnread
        let after = isRead ? 0 : max(1, current.unreadCount)
        let folder = panelFolder
        let folderID = panelFolderInfo?.id
        replacePanelRow(current.with(unreadCount: after))
        if let folderID { adjustFolderUnread([folderID: after - current.unreadCount]) }
        do {
            // Adjusts the inbox count itself, from the row as it was.
            try await setRead(conversations: [current], isRead)
        } catch {
            guard generation == mailboxGeneration else { return }
            if folder == panelFolder { replacePanelRow(current) }
            if let folderID { adjustFolderUnread([folderID: current.unreadCount - after]) }
            if !MailCancellation.isCancellation(error) { showPanelNotice(.failed) }
        }
    }

    func dismissPanelNotice() {
        panelNoticeTask?.cancel()
        panelNoticeTask = nil
        panelNotice = nil
    }

    private func showPanelNotice(_ notice: MailListNotice) {
        panelNoticeTask?.cancel()
        panelNotice = notice
        panelNoticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(notice.lifetime))
            guard !Task.isCancelled, let self, self.panelNotice == notice else { return }
            self.panelNotice = nil
        }
    }

    private func replacePanelRow(_ conversation: MailConversationSummary) {
        guard let index = panelList.firstIndex(where: { $0.id == conversation.id }) else { return }
        panelList[index] = conversation
    }

    /// Moves the panel folder's count (and the inbox's, when that is the folder) before the
    /// server's own counts come back.
    private func adjustPanelUnread(folder: MailFolderRef, folderID: String?, delta: Int) {
        guard delta != 0 else { return }
        if let folderID { adjustFolderUnread([folderID: delta]) }
        if folder == .distinguished(.inbox) || (folderID != nil && folderID == inboxFolderID), let count = inboxUnreadCount {
            inboxUnreadCount = max(0, count + delta)
        }
    }

    /// Whether a message sits in the folder the panel shows. A message with no folder on record
    /// counts as in it; so does any message while the panel folder's id is not known yet.
    private func isInPanelFolder(_ message: MailMessage) -> Bool {
        guard let parentFolderID = message.parentFolderID else { return true }
        let panelFolderID = panelFolderInfo?.id ?? (panelFolder == .distinguished(.inbox) ? inboxFolderID : nil)
        guard let panelFolderID else { return true }
        return parentFolderID == panelFolderID
    }

    /// The panel folder's entry in the tree (for its name and unread count).
    var panelFolderInfo: MailFolder? {
        switch panelFolder {
        case .distinguished(let name): folders.first { $0.distinguished == name }
        case .id(let id): folders.first { $0.id == id }
        }
    }

    static func storageValue(_ folder: MailFolderRef) -> String {
        switch folder {
        case .distinguished(let name): "distinguished:" + name.rawValue
        case .id(let id): "id:" + id
        }
    }

    static func folderRef(storageValue value: String?) -> MailFolderRef? {
        guard let value else { return nil }
        if value.hasPrefix("distinguished:"), let name = MailDistinguishedFolder(rawValue: String(value.dropFirst(14))) {
            return .distinguished(name)
        }
        if value.hasPrefix("id:"), value.count > 3 { return .id(String(value.dropFirst(3))) }
        return nil
    }

    /// Moves folder unread counts right away, before the server confirms them.
    func adjustFolderUnread(_ deltas: [String: Int]) {
        guard !deltas.isEmpty else { return }
        folders = folders.map { folder in
            guard let delta = deltas[folder.id], delta != 0 else { return folder }
            var copy = folder
            copy.unreadCount = max(0, folder.unreadCount + delta)
            return copy
        }
    }

    /// A page of a folder as the mail window lists it: conversations, or messages when the user
    /// turned grouping off (`byConversation`).
    func conversations(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter, byConversation: Bool = true) async throws -> MailConversationPage {
        try await performInMailbox("mail.list") { try await Self.listPage($0, in: folder, cursor: cursor, filter: filter, byConversation: byConversation) }
    }

    /// Conversations (`FindConversation`), or each message as a row of its own (`FindItem`).
    nonisolated static func listPage(
        _ provider: any MailProvider,
        in folder: MailFolderRef,
        cursor: MailListCursor,
        filter: MailListFilter,
        byConversation: Bool
    ) async throws -> MailConversationPage {
        // A page after a cursor starts with the row it was asked after (`droppingAnchor`).
        if byConversation { return try await provider.mailConversations(in: folder, cursor: cursor, filter: filter).droppingAnchor(of: cursor) }
        let page = try await provider.mailItems(in: folder, cursor: cursor, filter: filter, count: OWAMailPayloads.pageSize).droppingAnchor(of: cursor)
        return MailConversationPage(conversations: page.items.map(\.asListRow), totalInView: page.totalInView, nextCursor: page.nextCursor)
    }

    /// A thread, from the cache when `useCache` and it is there.
    ///
    /// Deleted Items is left out of a thread, except when the conversation is opened from there
    /// (`includingDeleted`): then it would come back empty. Such a thread bypasses the cache, so
    /// the two shapes of one conversation never stand in for each other.
    func thread(_ conversationID: String, useCache: Bool = true, includingDeleted: Bool = false) async throws -> MailThread {
        if !includingDeleted, useCache, let cached = threadCache[conversationID] {
            touch(conversationID)
            return cached
        }
        let ignored = includingDeleted ? [] : folders.filter { $0.distinguished == .deleteditems }.map(\.id)
        let loaded = try await performInMailbox("mail.thread") {
            try await $0.mailThread(conversationID: conversationID, ignoringFolders: ignored)
        }
        if !includingDeleted { store(loaded) }
        return loaded
    }

    /// One message opened alone from a list of messages: a thread of that message, cached under
    /// its id. It comes whole (`GetItem`), with the quoted history, as Outlook shows a message.
    func messageThread(_ ref: MailItemRef, useCache: Bool = true) async throws -> MailThread {
        if useCache, let cached = threadCache[ref.id] {
            touch(ref.id)
            return cached
        }
        let message = try await fullMessage(MailItemRef(id: ref.id, changeKey: nil))
        let loaded = MailThread(id: ref.id, messages: [message], totalMessageCount: 1)
        store(loaded)
        return loaded
    }

    func fullMessage(_ ref: MailItemRef) async throws -> MailMessage {
        try await performInMailbox("mail.message") { try await $0.mailMessage(ref) }
    }

    /// A message whole for the reader: the text with the quoted history and every inline
    /// attachment. Neither changes once a message is sent, so it is kept with the threads, and
    /// the inbox panel's reader (a new one each time it opens) does not ask again. A draft can
    /// change and is read anew.
    func wholeMessage(_ ref: MailItemRef) async throws -> MailMessage {
        if let cached = wholeMessageCache[ref.id] {
            wholeMessageOrder.removeAll { $0 == ref.id }
            wholeMessageOrder.append(ref.id)
            return cached
        }
        let message = try await fullMessage(MailItemRef(id: ref.id, changeKey: nil))
        guard !message.isDraft else { return message }
        wholeMessageCache[ref.id] = message
        wholeMessageOrder.removeAll { $0 == ref.id }
        wholeMessageOrder.append(ref.id)
        while wholeMessageOrder.count > Self.wholeMessageCacheLimit {
            wholeMessageCache[wholeMessageOrder.removeFirst()] = nil
        }
        return message
    }

    /// Downloads an attachment into `destination`, replacing a file there. Streams to disk, so
    /// any size the server gives out works.
    func saveAttachment(_ info: MailAttachmentInfo, to destination: URL) async throws {
        let id = info.id
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: staging) }
        let download = staging.appendingPathComponent(destination.lastPathComponent)
        try await performInMailbox("mail.attachment") { try await $0.mailAttachmentFile(id: id, to: download) }
        try Task.checkCancellation()
        // No suspension between validating the mailbox and publishing the quarantined file.
        try MailAttachmentFiles.quarantine(download)
        try MailAttachmentPlacement.place(download, at: destination)
    }

    /// Inline images of a message by `ContentId`, for `cid:` references in its body. Images that
    /// fail or are too large are left out: the body shows the server's blank pixel instead.
    /// `skipping`: lowercased ids of images already at hand.
    func inlineImages(for message: MailMessage, skipping: Set<String> = []) async -> [String: (data: Data, type: String)] {
        var images: [String: (data: Data, type: String)] = [:]
        var total = 0
        for info in message.attachments where info.isInline && info.contentType.hasPrefix("image/") {
            guard let contentID = info.contentID, !skipping.contains(contentID.lowercased()), info.size <= Self.inlineImageLimit, total + info.size <= 4 * Self.inlineImageLimit else { continue }
            let id = info.id
            if let data = try? await perform("mail.inlineImage", { try await $0.mailAttachment(id: id, maxBytes: Self.inlineImageLimit) }) {
                images[contentID] = (data, info.contentType)
                total += data.count
            }
        }
        return images
    }

    @discardableResult
    func setRead(_ message: MailMessage, _ isRead: Bool) async throws -> MailMessage {
        let ref = message.ref
        let target = MailItemTarget(ref, kind: message.kind)
        let newRef = try await performInMailbox("mail.setRead") { try await $0.mailUpdate([target], .isRead(isRead)) }.first ?? ref
        let updated = message.with(ref: newRef, isRead: isRead)
        replaceInCache(updated)
        // The panel's row follows a message read in the panel or the window. `message` is the
        // message as the server held it before this change. The row counts only its folder's
        // messages: a copy a rule moved elsewhere, or a reply in Sent Items, leaves it alone.
        if message.isRead != isRead, isInPanelFolder(message), let row = panelList.first(where: { $0.holds(message) }) {
            replacePanelRow(row.with(unreadCount: max(0, row.unreadCount + (isRead ? -1 : 1))))
        }
        if message.parentFolderID == nil || message.parentFolderID == inboxFolderID {
            if let count = inboxUnreadCount { inboxUnreadCount = max(0, count + (isRead ? -1 : 1)) }
            // One message less: the conversation stays while others in it are unread.
            if isRead, !message.isRead, let conversationID = message.conversationID { reduceUnreadLists([conversationID: 1]) }
        }
        changeGeneration += 1
        return updated
    }

    @discardableResult
    func setCategories(_ message: MailMessage, _ categories: [String]) async throws -> MailMessage {
        let ref = message.ref
        let target = MailItemTarget(ref, kind: message.kind)
        let newRef = try await performInMailbox("mail.categories") { try await $0.mailUpdate([target], .categories(categories)) }.first ?? ref
        let updated = message.with(ref: newRef, categories: categories)
        replaceInCache(updated)
        changeGeneration += 1
        return updated
    }

    @discardableResult
    func setFlag(_ message: MailMessage, _ flagged: Bool) async throws -> MailMessage {
        let ref = message.ref
        let target = MailItemTarget(ref, kind: message.kind)
        let newRef = try await performInMailbox("mail.flag") { try await $0.mailUpdate([target], .flag(flagged ? .flagged : .notFlagged)) }.first ?? ref
        let updated = message.with(ref: newRef, isFlagged: flagged)
        replaceInCache(updated)
        changeGeneration += 1
        return updated
    }

    /// Moves messages; "delete" is a move to Deleted Items. Ids change, so the cached thread goes.
    func move(_ messages: [MailMessage], to folder: MailFolderRef) async throws {
        let refs = messages.map(\.ref)
        _ = try await performInMailbox("mail.move") { try await $0.mailMove(refs, to: folder) }
        let conversations = Set(messages.compactMap(\.conversationID))
        for conversationID in conversations { evict(conversationID) }
        for message in messages { evict(message.ref.id) }
        dropFromUnreadLists(conversations)
        changeGeneration += 1
    }

    // MARK: - Whole conversations (list actions)

    /// Marks conversations read or unread in one request. "Unread" marks only the newest message,
    /// as Outlook does; "read" marks every message the folder holds.
    func setRead(conversations: [MailConversationSummary], _ isRead: Bool) async throws {
        // `IsRead` goes as `Message` whatever the item is (`OWAMailPayloads.itemType`): which
        // message is an invitation does not matter here, so no thread is read to find out.
        let refs = conversations.flatMap { conversation in
            (isRead ? conversation.itemRefs : Array(conversation.itemRefs.prefix(1))).map { MailItemTarget($0, kind: .note) }
        }
        guard !refs.isEmpty else { return }
        for chunk in refs.chunked(Self.bulkPageSize) {
            _ = try await performInMailbox("mail.setRead") { try await $0.mailUpdate(chunk, .isRead(isRead)) }
        }
        evict(rows: conversations)
        if isRead { reduceUnreadLists(unreadLeaving(conversations)) }
        let inboxDelta = conversations.filter { $0.parentFolderID == nil || $0.parentFolderID == inboxFolderID }
            .reduce(0) { $0 + (isRead ? -$1.unreadCount : (($1.unreadCount == 0) ? 1 : 0)) }
        if let count = inboxUnreadCount { inboxUnreadCount = max(0, count + inboxDelta) }
        changeGeneration += 1
    }

    // MARK: - Read marks from AI assistants (MCP `set_mail_read`)

    /// The messages a read mark touches in a thread, by the rule of `setRead(conversations:)`:
    /// every message for "read"; for "unread" only the newest one, as Outlook does — the newest
    /// one the user received, since a thread also holds their own replies and drafts.
    nonisolated static func readMarkTargets(in thread: MailThread, _ isRead: Bool, ownAddress: String?) -> [MailItemTarget] {
        let messages: [MailMessage]
        if isRead {
            messages = thread.messages
        } else {
            let own = ownAddress?.lowercased()
            let received = thread.messages.filter { message in
                !message.isDraft && (own == nil || message.from?.email?.lowercased() != own)
            }
            messages = Array((received.first ?? thread.messages.first).map { [$0] } ?? [])
        }
        // `IsRead` goes as `Message` whatever the item is, as in `setRead(conversations:)`.
        return messages.map { MailItemTarget($0.ref, kind: .note) }
    }

    /// Marks whole threads read or unread for an MCP client: the same `UpdateItem` as the
    /// window's marks (`readMarkTargets`), as few requests as `bulkPageSize` allows. It goes
    /// through `run` — MCP's own budget and circuit breaker, to `accountID`'s mailbox — not
    /// through `perform`, which serves the mail window's account and only while mail is on in
    /// the app.
    ///
    /// Exchange marks the other items when one of them fails, so the answer is per thread, in
    /// order: `nil` when every target was marked, else the first error of one of its targets.
    /// A request that fails as a whole (budget, connection) stops the ones after it.
    ///
    /// When `accountID` is the account this service shows, the popover's unread lists, the inbox
    /// panel, the folder counts and the menu bar count follow the messages that were marked, as
    /// after a mark in the app. `threads` are as the server held them before the mark: what
    /// changes is what was different.
    func setRead(
        threads: [MailThread],
        _ isRead: Bool,
        accountID: UUID,
        ownAddress: String?,
        via run: (_ operation: @Sendable (any MailProvider) async throws -> [Result<MailItemRef, MailError>]) async throws -> [Result<MailItemRef, MailError>]
    ) async -> [(any Error)?] {
        let targetsByThread = threads.map { Self.readMarkTargets(in: $0, isRead, ownAddress: ownAddress) }
        var failedIDs: [String: any Error] = [:]
        var stop: (any Error)?
        for chunk in targetsByThread.flatMap({ $0 }).chunked(Self.bulkPageSize) {
            if let stop {
                for target in chunk { failedIDs[target.ref.id] = stop }
                continue
            }
            do {
                let results = try await run { try await $0.mailUpdateEach(chunk, .isRead(isRead)) }
                for (target, result) in zip(chunk, results) {
                    if case .failure(let error) = result { failedIDs[target.ref.id] = error }
                }
            } catch {
                stop = error
                for target in chunk { failedIDs[target.ref.id] = error }
            }
        }
        let outcome = targetsByThread.map { targets in targets.lazy.compactMap { failedIDs[$0.ref.id] }.first }
        guard accountID == account?.id else { return outcome }

        var inboxDelta = 0
        var folderDeltas: [String: Int] = [:]
        var unreadListCounts: [String: Int] = [:]
        for ((thread, threadTargets), failure) in zip(zip(threads, targetsByThread), outcome) {
            let ids = Set(threadTargets.map(\.ref.id)).subtracting(failedIDs.keys)
            let changed = thread.messages.filter { ids.contains($0.ref.id) && $0.isRead != isRead }
            let step = isRead ? -1 : 1
            evict(thread.id)
            for message in thread.messages { evict(message.ref.id) }
            guard !changed.isEmpty else { continue }
            for message in changed {
                if let folderID = message.parentFolderID { folderDeltas[folderID, default: 0] += step }
                if message.parentFolderID == nil || message.parentFolderID == inboxFolderID { inboxDelta += step }
            }
            // A thread read through leaves the unread lists (they hold inbox conversations).
            if isRead, failure == nil { unreadListCounts[thread.id] = Int.max }
            // The panel's row counts only its folder's messages: a conversation row by the
            // thread's id, a message row (grouping off) by its own.
            for row in panelList {
                if row.isSingleMessage {
                    guard changed.contains(where: { $0.ref.id == row.id }) else { continue }
                    replacePanelRow(row.with(unreadCount: isRead ? 0 : 1))
                } else if row.id == thread.id {
                    let inPanel = changed.filter(isInPanelFolder).count
                    guard inPanel > 0 else { continue }
                    replacePanelRow(row.with(unreadCount: max(0, row.unreadCount + step * inPanel)))
                }
            }
        }
        adjustFolderUnread(folderDeltas)
        if let count = inboxUnreadCount { inboxUnreadCount = max(0, count + inboxDelta) }
        if !unreadListCounts.isEmpty { reduceUnreadLists(unreadListCounts) }
        changeGeneration += 1
        return outcome
    }

    func setFlag(conversations: [MailConversationSummary], _ flagged: Bool) async throws {
        var newest: [MailItemTarget] = []
        for conversation in conversations {
            if let first = await targets(in: conversation).first { newest.append(first) }
        }
        let refs = newest
        guard !refs.isEmpty else { return }
        _ = try await performInMailbox("mail.flag") { try await $0.mailUpdate(refs, .flag(flagged ? .flagged : .notFlagged)) }
        evict(rows: conversations)
        changeGeneration += 1
    }

    /// The conversation's messages with what each one is. `FindConversation` names only the
    /// classes the thread holds, not which message has which: when an invitation and replies to
    /// it share a thread, the thread itself says (a message it does not hold counts as a note).
    /// A conversation listed in Deleted Items is read with that folder, or its messages are not
    /// in the thread at all.
    private func targets(in conversation: MailConversationSummary) async -> [MailItemTarget] {
        if let kind = conversation.uniformItemKind {
            return conversation.itemRefs.map { MailItemTarget($0, kind: kind) }
        }
        let deletedItemsID = folders.first { $0.distinguished == .deleteditems }?.id
        let inDeletedItems = conversation.parentFolderID != nil && conversation.parentFolderID == deletedItemsID
        let kinds = Dictionary(
            ((try? await thread(conversation.id, includingDeleted: inDeletedItems))?.messages ?? []).map { ($0.ref.id, $0.kind) },
            uniquingKeysWith: { first, _ in first }
        )
        return conversation.itemRefs.map { MailItemTarget($0, kind: kinds[$0.id] ?? .note) }
    }

    func move(conversations: [MailConversationSummary], to folder: MailFolderRef) async throws {
        let refs = conversations.flatMap(\.itemRefs)
        guard !refs.isEmpty else { return }
        for chunk in refs.chunked(Self.bulkPageSize) {
            _ = try await performInMailbox("mail.move") { try await $0.mailMove(chunk, to: folder) }
        }
        evict(rows: conversations)
        reduceUnreadLists(unreadLeaving(conversations))
        changeGeneration += 1
    }

    /// "Delete" with a way back: moves the conversations to Deleted Items and keeps the ids the
    /// messages got there, by the folder each one left. When the server does not name every new
    /// id, the deletion stands but cannot be undone.
    func delete(conversations: [MailConversationSummary], from folder: MailFolderRef) async throws -> MailDeletion {
        let moves = conversations.flatMap { conversation in
            let source: MailFolderRef = conversation.parentFolderID.map { .id($0) } ?? folder
            return conversation.itemRefs.map { (ref: $0, source: source) }
        }
        var restore: [MailFolderRef: [MailItemRef]] = [:]
        var complete = true
        for chunk in moves.chunked(Self.bulkPageSize) {
            let refs = chunk.map(\.ref)
            let moved = try await performInMailbox("mail.move") { try await $0.mailMove(refs, to: .distinguished(.deleteditems)) }
            if moved.count == chunk.count {
                for (new, entry) in zip(moved, chunk) { restore[entry.source, default: []].append(new) }
            } else {
                complete = false
            }
        }
        evict(rows: conversations)
        reduceUnreadLists(unreadLeaving(conversations))
        changeGeneration += 1
        return MailDeletion(conversations: conversations, restore: complete ? restore : [:])
    }

    /// Moves what `delete` took back to the folders it came from.
    func restore(_ deletion: MailDeletion) async throws {
        for (folder, refs) in deletion.restore {
            for chunk in refs.chunked(Self.bulkPageSize) {
                _ = try await performInMailbox("mail.move") { try await $0.mailMove(chunk, to: folder) }
            }
        }
        evict(rows: deletion.conversations)
        changeGeneration += 1
    }

    /// Marks everything unread in a folder as read: pages of unread messages (`FindItem`), each
    /// marked with one `UpdateItem`. Stops at `markAllReadLimit`; returns how many were marked.
    @discardableResult
    func markAllRead(in folder: MailFolderRef, progress: ((Int) -> Void)? = nil) async throws -> Int {
        var marked = 0
        while marked < Self.markAllReadLimit {
            // Always the first page: what was just marked drops out of the unread view.
            let page = try await performInMailbox("mail.markAllRead") {
                try await $0.mailItems(in: folder, cursor: .first, filter: .unread, count: Self.bulkPageSize)
            }
            let refs = page.items.filter { !$0.isRead }.map { MailItemTarget($0.ref, kind: $0.kind) }
            guard !refs.isEmpty else { break }
            _ = try await performInMailbox("mail.markAllRead") { try await $0.mailUpdate(refs, .isRead(true)) }
            marked += refs.count
            progress?(marked)
            if page.nextCursor == nil { break }
        }
        threadCache = [:]
        threadOrder = []
        if case .distinguished(.inbox) = folder { applyUnreadPage([], full: false); inboxUnreadCount = 0 }
        if case .id(let id) = folder, id == inboxFolderID { applyUnreadPage([], full: false); inboxUnreadCount = 0 }
        changeGeneration += 1
        return marked
    }

    private func dropFromUnreadLists(_ conversationIDs: Set<String>) {
        latestUnread.removeAll { conversationIDs.contains($0.id) }
        peopleUnread.removeAll { conversationIDs.contains($0.id) }
    }

    /// Takes unread messages off conversations in the unread lists, by conversation id; one with
    /// none left goes. A conversation dropped while it still has unread mail would stay out: the
    /// next check reads the list again only when the inbox count differs, and it already agrees.
    private func reduceUnreadLists(_ counts: [String: Int]) {
        func reduced(_ list: [MailConversationSummary]) -> [MailConversationSummary] {
            list.compactMap { conversation in
                guard let count = counts[conversation.id] else { return conversation }
                let left = conversation.unreadCount - count
                return left > 0 ? conversation.with(unreadCount: left) : nil
            }
        }
        latestUnread = reduced(latestUnread)
        peopleUnread = reduced(peopleUnread)
    }

    /// The unread messages list rows take out of their conversations when they are read, moved or
    /// deleted: a conversation row takes all of it, a message row only itself (when unread).
    private func unreadLeaving(_ rows: [MailConversationSummary]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for row in rows {
            if row.isSingleMessage {
                if row.isUnread { counts[row.conversationKey, default: 0] += row.unreadCount }
            } else {
                counts[row.id] = Int.max
            }
        }
        return counts
    }

    // MARK: - Moves and flags from AI assistants (MCP `move_mail`, `set_mail_flag`)

    /// What an MCP client moved, as the popover, the inbox panel and the folder counts show it:
    /// the moved messages leave the source folder's rows and counts and join the destination's
    /// count. The cached threads go (the messages have new ids). Nothing is read from the server:
    /// the next check of the inbox corrects what this guessed. Only for the account this service
    /// shows.
    func mailMovedByAssistant(_ moves: [MCPMailMove], accountID: UUID) {
        guard accountID == account?.id, !moves.isEmpty else { return }
        let inboxID = inboxFolderID ?? folders.first { $0.distinguished == .inbox }?.id
        var folderDeltas: [String: Int] = [:]
        var inboxDelta = 0
        var unreadLeaving: [String: Int] = [:]
        for move in moves {
            evict(move.conversationID)
            evict(move.oldID)
            guard !move.isRead else { continue }
            folderDeltas[move.fromFolderID, default: 0] -= 1
            folderDeltas[move.toFolderID, default: 0] += 1
            if move.fromFolderID == inboxID {
                inboxDelta -= 1
                unreadLeaving[move.conversationID, default: 0] += 1
            }
            if move.toFolderID == inboxID { inboxDelta += 1 }
        }
        let panelFolderID = panelFolderInfo?.id ?? (panelFolder == .distinguished(.inbox) ? inboxID : nil)
        let movedIDs = Set(moves.map(\.oldID))
        let leftPanel = Set(moves.filter { $0.fromFolderID == panelFolderID }.map(\.conversationID))
        let rowsBefore = panelList.count
        panelList.removeAll { row in row.isSingleMessage ? movedIDs.contains(row.id) : leftPanel.contains(row.id) }
        if panelList.count != rowsBefore { panelRowsRevision += 1 }
        adjustFolderUnread(folderDeltas)
        if let count = inboxUnreadCount { inboxUnreadCount = max(0, count + inboxDelta) }
        if !unreadLeaving.isEmpty { reduceUnreadLists(unreadLeaving) }
        changeGeneration += 1
    }

    /// What an MCP client flagged or unflagged: the panel's rows show it, the cached threads go.
    func mailFlaggedByAssistant(conversationIDs: [String], messageIDs: [String], flagged: Bool, accountID: UUID) {
        guard accountID == account?.id else { return }
        let conversations = Set(conversationIDs)
        let messages = Set(messageIDs)
        for id in conversations.union(messages) { evict(id) }
        for row in panelList where row.isSingleMessage ? messages.contains(row.id) : conversations.contains(row.id) {
            replacePanelRow(row.with(isFlagged: flagged))
        }
        changeGeneration += 1
    }

    // MARK: - Meetings

    /// Answers a meeting request from its message, through the calendar (so the popover updates).
    func respond(to message: MailMessage, action: MeetingResponseAction) async throws -> Bool {
        guard let calendarItemID = message.meeting?.associatedCalendarItemID, let backend else { return false }
        guard !isBlocked else { throw MailError.blocked(Self.blockedMessage) }
        let answered = try await backend.respondToMailMeeting(calendarItemID: calendarItemID, action: action)
        if answered { changeGeneration += 1 }
        return answered
    }

    func meetingResponse(for message: MailMessage) -> MeetingResponseType? {
        message.meeting?.associatedCalendarItemID.flatMap { backend?.mailMeetingResponse(calendarItemID: $0) }
    }

    /// A meeting request whose meeting the calendar already shows as cancelled: answering it
    /// would only get `ErrorCalendarIsCancelledForAccept` back from Exchange.
    func isMeetingCancelled(for message: MailMessage) -> Bool {
        guard let id = message.meeting?.associatedCalendarItemID else { return false }
        return backend?.mailMeetingIsCancelled(calendarItemID: id) ?? false
    }

    /// Mail about a meeting: conversations with its subject, and mail from its people. Two
    /// searches; called only when the user asks for it in the meeting card.
    func relatedMail(title: String, people: [String], limit: Int = 8) async throws -> [MailConversationSummary] {
        var results: [MailConversationSummary] = []
        let subject = MailRelatedSearch.subjectQuery(title)
        if !subject.isEmpty {
            results += try await search(MailSearchQuery(text: subject), offset: 0, count: limit).conversations
        }
        let addresses = Array(people.prefix(3))
        for address in addresses where results.count < limit * 2 {
            var query = MailSearchQuery(text: "")
            query.from = [address]
            query.receivedFrom = AppTimeZone.calendar.date(byAdding: .day, value: -30, to: Date())
            results += try await search(query, offset: 0, count: 5).conversations
        }
        endSearch()
        var seen = Set<String>()
        return results
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.lastDelivery ?? .distantPast) > ($1.lastDelivery ?? .distantPast) }
            .prefix(limit)
            .map { $0 }
    }

    func search(_ query: MailSearchQuery, offset: Int, count: Int = OWAMailPayloads.pageSize) async throws -> MailSearchPage {
        try await performInMailbox("mail.search") { try await $0.mailSearch(query, offset: offset, count: count) }
    }

    func endSearch() {
        guard let account, let provider = backend?.mailProvider(accountID: account.id), !isBlocked else { return }
        Task { await provider.mailEndSearch() }
    }

    /// Sends (or saves) a message the user wrote in the compose window.
    @discardableResult
    /// Saves to Drafts. Sending never goes through here: see `prepareSend`.
    func saveDraft(_ outgoing: MailOutgoing) async throws -> MailItemRef? {
        var copy = outgoing
        copy.send = false
        let draft = copy
        let generation = mailboxGeneration
        let result = try await perform("mail.draft") { try await $0.mailSend(draft) }
        if generation == mailboxGeneration { changeGeneration += 1 }
        return result
    }

    var otherMailboxMessage: String {
        localization?.tr("mail.compose.otherMailbox") ?? "Switch back to the original mailbox to continue editing this draft."
    }

    func requireComposeAccount(_ owner: MailboxIdentity?) throws {
        guard let owner, owner == mailbox else { throw MailError.blocked(otherMailboxMessage) }
    }

    /// Step one of sending: a draft on the server, read back. Nothing is sent yet; the draft is
    /// deleted again if it cannot be read and the same mailbox is still active.
    func prepareSend(_ outgoing: MailOutgoing) async throws -> MailPreparedSend {
        var copy = outgoing
        copy.send = false
        let draft = copy
        guard let owner = mailbox else { throw MailError.notSupported }
        let generation = mailboxGeneration
        guard let ref = try await performInMailbox("mail.prepare", { try await $0.mailSend(draft) }) else {
            throw MailError.serverError("no draft id")
        }
        do {
            let message = try await performInMailbox("mail.prepare.review") { try await $0.mailDraftForReview(ref) }
            return try MailPreparedSend.make(draft: message, outgoing: outgoing, mailbox: owner)
        } catch {
            if generation == mailboxGeneration, mailbox == owner {
                try? await perform("mail.prepare.discard") { try await $0.mailDeleteDraft(ref) }
            }
            throw error
        }
    }

    /// Step two: sends the reviewed draft as it is.
    func sendPrepared(_ prepared: MailPreparedSend) async throws {
        try requireComposeAccount(prepared.mailbox)
        let generation = mailboxGeneration
        try await perform("mail.send") { try await $0.mailSendDraft(prepared.draft) }
        guard generation == mailboxGeneration else { return }
        if let ref = prepared.outgoing.reference,
           let conversation = threadCache.first(where: { $0.value.messages.contains { $0.ref.id == ref.id } })?.key {
            evict(conversation)
        }
        changeGeneration += 1
    }

    /// Drops a reviewed draft the user decided not to send.
    func discardPrepared(_ prepared: MailPreparedSend) async {
        guard mailbox == prepared.mailbox else { return }
        try? await perform("mail.discard") { try await $0.mailDeleteDraft(prepared.draft) }
    }

    /// Looks the user's own address up once per account.
    /// Without it nothing can be told external, so it is looked up again until it is known: by
    /// the mail window, the compose window and every inbox check.
    func resolveOwnAddress() async {
        guard ownAddress == nil, !isResolvingOwnAddress, isAvailable, !isBlocked, let account, let backend else { return }
        let generation = mailboxGeneration
        isResolvingOwnAddress = true
        defer { if generation == mailboxGeneration { isResolvingOwnAddress = false } }
        let address = await backend.ownMailAddress(accountID: account.id)
        if generation == mailboxGeneration, self.account?.id == account.id { ownAddress = address }
    }

    var ownDomain: String? {
        ownAddress.flatMap { $0.split(separator: "@").last.map { String($0).lowercased() } }
    }

    /// The calendar's time for the meeting an invitation in the list is about.
    func meetingInterval(forTopic topic: String) -> DateInterval? {
        backend?.mailMeetingInterval(topic: topic)
    }

    /// The sender is outside the organization: the server's warning was in the preview, or the
    /// address is in another domain. Every place that shows a stripped preview tags it with this.
    func isExternalSender(_ conversation: MailConversationSummary) -> Bool {
        conversation.hasExternalBanner || isExternal(conversation.senderEmail)
    }

    /// Outside the user's mail domain; `false` while the domain is unknown.
    func isExternal(_ email: String?) -> Bool {
        guard let email, let domain = ownDomain, let at = email.lastIndex(of: "@") else { return false }
        let other = email[email.index(after: at)...].lowercased()
        return other != domain && !other.hasSuffix("." + domain)
    }

    /// Address book suggestions for the compose window's recipient fields.
    func suggestRecipients(_ query: String) async -> [ResolvedAttendee] {
        guard isAvailable, !isBlocked, let account, let backend,
              query.trimmingCharacters(in: .whitespaces).count >= 2,
              let provider = backend.mailProvider(accountID: account.id) else { return [] }
        let generation = mailboxGeneration
        do {
            let people = try await backend.findMailPeople(query: query, accountID: account.id)
            guard generation == mailboxGeneration, self.account?.id == account.id else { return [] }
            return people
        } catch {
            report(error, from: provider, context: "mail.findPeople")
            return []
        }
    }

    // MARK: - Window and compose

    func open(conversationID: String, folder: MailFolderRef? = nil) {
        openRequest = MailOpenRequest(conversationID: conversationID, folder: folder)
    }

    /// Opens the conversation of one message, with that message unfolded and scrolled to.
    func open(messageID: String, folder: MailFolderRef? = nil) {
        openRequest = MailOpenRequest(conversationID: "", folder: folder, messageID: messageID)
    }

    /// Opens the window with a notice instead of a conversation: a link it could not follow.
    func openWindow(notice: MailListNotice) {
        openRequest = MailOpenRequest(conversationID: "", notice: notice)
    }

    var allowsReaderActions: Bool { PresentationPrivacy.current(in: defaults).permitsInteraction }

    /// The single compose scene owns its draft in a StateObject keyed by request ID.
    /// Bringing it forward must preserve that ID, including during an in-flight send.
    func prepareBlankMessage() {
        guard composeRequest == nil else { return }
        compose(MailComposeRequest(kind: .new, original: nil, to: [], cc: [], subject: "", body: ""))
    }

    func compose(_ request: MailComposeRequest) {
        guard composeRequest == nil else {
            composeConflict = true
            return
        }
        var bound = request
        if bound.mailbox == nil { bound.mailbox = mailbox }
        composeRequest = bound
    }

    /// An old window can disappear after its successor has opened.
    func composeDidClose(requestID: UUID) {
        guard composeRequest?.id == requestID else { return }
        composeRequest = nil
        composeConflict = false
    }

    func windowDidAppear(_ model: MailWindowModel) {
        mailWindow = model
        isWindowOpen = true
        cacheClearTask?.cancel()
        cacheClearTask = nil
    }

    func windowDidDisappear(_ model: MailWindowModel) {
        guard mailWindow === model else { return }
        mailWindow = nil
        isWindowOpen = false
        endSearch()
        scheduleCacheClear()
    }

    /// The inbox panel shows a message: the threads it reads stay in memory as long as the
    /// window's do, and go the same time after the panel goes back to its list.
    func panelReaderDidAppear() {
        isPanelReaderOpen = true
        cacheClearTask?.cancel()
        cacheClearTask = nil
    }

    func panelReaderDidDisappear() {
        isPanelReaderOpen = false
        scheduleCacheClear()
    }

    private func scheduleCacheClear() {
        cacheClearTask?.cancel()
        guard !isWindowOpen, !isPanelReaderOpen else { return }
        cacheClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.cacheLingerAfterClose))
            guard !Task.isCancelled, let self, !self.isWindowOpen, !self.isPanelReaderOpen else { return }
            self.threadCache = [:]
            self.threadOrder = []
            self.wholeMessageCache = [:]
            self.wholeMessageOrder = []
        }
    }

    // MARK: - Cache

    private func store(_ thread: MailThread) {
        threadCache[thread.id] = thread
        touch(thread.id)
        while threadOrder.count > Self.threadCacheLimit {
            let oldest = threadOrder.removeFirst()
            threadCache[oldest] = nil
        }
    }

    private func touch(_ id: String) {
        threadOrder.removeAll { $0 == id }
        threadOrder.append(id)
    }

    private func evict(_ id: String) {
        threadCache[id] = nil
        threadOrder.removeAll { $0 == id }
    }

    /// What the cache holds for list rows: a row of one message is cached under its own id, and
    /// the conversation it belongs to changed with it; a conversation row changed each of its
    /// messages.
    private func evict(rows: [MailConversationSummary]) {
        for row in rows {
            evict(row.id)
            if row.isSingleMessage, let conversationID = row.messageConversationID { evict(conversationID) }
            // Its messages, as opened alone from a list of messages (before grouping was switched).
            if !row.isSingleMessage { for ref in row.itemRefs { evict(ref.id) } }
        }
    }

    /// Puts a changed message into the cached thread of its conversation and into its own (the
    /// message opened alone from a list of messages).
    private func replaceInCache(_ message: MailMessage) {
        let conversationKey = message.conversationID ?? threadCache.first(where: { $0.key != message.ref.id && $0.value.messages.contains { $0.ref.id == message.ref.id } })?.key
        for key in [conversationKey, message.ref.id].compactMap({ $0 }) {
            guard let thread = threadCache[key] else { continue }
            let messages = thread.messages.map { $0.ref.id == message.ref.id ? message : $0 }
            threadCache[key] = MailThread(id: thread.id, messages: messages, totalMessageCount: thread.totalMessageCount)
        }
    }

    var cachedThreadCount: Int { threadCache.count }

    private func providersChanged() {
        clearState()
        // A folder id belongs to one account: another account starts from its inbox. Providers
        // are rebuilt at launch and on every credentials edit too, so only a different account
        // counts. (Turning mail off and on keeps the choice: `clearState` does not touch it.)
        if case .id = panelFolder, let owner = defaults.string(forKey: Self.panelFolderAccountKey),
           owner != account?.id.uuidString {
            resetPanelFolder()
        }
        if settings.enabled { Task { await checkInbox() } }
    }

    private func clearState() {
        mailboxGeneration += 1
        panelListGeneration += 1
        isChecking = false
        isResolvingOwnAddress = false
        panelLoadsInFlight = 0
        isLoadingMorePanelList = false
        lastCountsRefresh = nil
        seenUnreadIDs = nil
        peopleUnread = []
        unreadPageWasFull = false
        openRequest = nil
        threadCache = [:]
        threadOrder = []
        wholeMessageCache = [:]
        wholeMessageOrder = []
        folders = []
        inboxUnreadCount = nil
        latestUnread = []
        panelList = []
        panelNextCursor = nil
        panelListLoaded = nil
        panelListFailed = false
        panelListFailedOnConnection = false
        panelWanted = false
        dismissPanelNotice()
        lastChecked = nil
        inboxFolderID = nil
        ownAddress = nil
        checkState = .idle
    }
}

/// What a delete moved to Deleted Items, to move it back.
struct MailDeletion: Equatable, Identifiable, Sendable {
    let id = UUID()
    /// The conversations as the list showed them.
    let conversations: [MailConversationSummary]
    /// The messages' new ids in Deleted Items, by the folder each one came from.
    let restore: [MailFolderRef: [MailItemRef]]

    var canUndo: Bool { !restore.isEmpty }
}

/// The short line under a mail list after a swipe or a delete.
enum MailListNotice: Equatable, Sendable {
    /// Moved to Deleted Items. `positions` are the rows' places in the list they left, and
    /// `folder` that list's folder: Undo puts them back there only if it still shows that folder.
    case deleted(MailDeletion, positions: [String: Int], folder: MailFolderRef)
    /// The server refused a swipe; the row is back as it was.
    case failed
    /// Undo did not get through: the conversation stays in Deleted Items.
    case undoFailed
    /// A link (`owawidget://`) named a message this copy of the app no longer knows: an MCP
    /// short id from before a restart, say.
    case linkNotFound
    /// A link named a message of another account than the one the window shows.
    case linkOtherAccount

    /// Seconds on screen: long enough to reach Undo, short enough not to linger.
    var lifetime: Double {
        switch self {
        case .deleted: 6
        case .failed, .undoFailed: 4
        case .linkNotFound, .linkOtherAccount: 8
        }
    }
}

/// Folder order for the sidebar: system folders first in a fixed order, then the rest as a tree
/// sorted by name, children right after their parent.
enum MailFolderTree {
    static let systemOrder: [MailDistinguishedFolder] = [.inbox, .drafts, .sentitems, .archive, .deleteditems, .junkemail, .outbox]

    static func ordered(_ folders: [MailFolder]) -> [MailFolder] {
        let system = systemOrder.compactMap { name in folders.first { $0.distinguished == name } }
        let systemIDs = Set(system.map(\.id))
        let root = folders.first { $0.distinguished == .msgfolderroot }
        let rest = folders.filter { !systemIDs.contains($0.id) && $0.id != root?.id }
        let ids = Set(folders.map(\.id))
        var byParent: [String: [MailFolder]] = [:]
        var tops: [MailFolder] = []
        for folder in rest {
            if let parent = folder.parentID, ids.contains(parent), parent != root?.id {
                byParent[parent, default: []].append(folder)
            } else {
                tops.append(folder)
            }
        }
        var result = system
        var visited = Set<String>()
        func appendTree(_ folder: MailFolder) {
            guard visited.insert(folder.id).inserted else { return }
            if !systemIDs.contains(folder.id) { result.append(folder) }
            for child in (byParent[folder.id] ?? []).sorted(by: nameOrder) { appendTree(child) }
        }
        // Children of system folders (Inbox subfolders) follow the custom ones, under their parent.
        for folder in system { for child in (byParent[folder.id] ?? []).sorted(by: nameOrder) { appendTree(child) } }
        for folder in tops.sorted(by: nameOrder) { appendTree(folder) }
        return result
    }

    /// Nesting depth below the mailbox root, for indentation.
    static func depth(of folder: MailFolder, in folders: [MailFolder]) -> Int {
        let byID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var depth = 0
        var current = folder.parentID
        while let id = current, let parent = byID[id], depth < 8 {
            depth += 1
            current = parent.parentID
        }
        return depth
    }

    private static func nameOrder(_ a: MailFolder, _ b: MailFolder) -> Bool {
        a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
    }
}

/// The words of a meeting title worth searching mail for: no "RE:"/"FW:", no brackets noise.
enum MailRelatedSearch {
    static func subjectQuery(_ title: String) -> String {
        var text = title
        for prefix in ["re:", "fw:", "fwd:", "отв:", "пересл:"] {
            while text.lowercased().hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        }
        let words = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 }
        return words.prefix(6).joined(separator: " ")
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
