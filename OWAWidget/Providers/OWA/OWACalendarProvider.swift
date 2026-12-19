import Foundation
import os.log

actor OWACalendarProvider: CalendarProvider {
    nonisolated let account: CalendarAccount
    private let client: OWAClient
    private let urlDetector = MeetingURLDetector()
    private let log = Logger(subsystem: "com.owawidget", category: "OWACalendarProvider")
    /// The user's category list (lowercased name → colour preset) and when it was last asked for.
    /// `colors` stays `nil` while the list is unknown; a failed refresh keeps the previous one.
    private var categoryList: (colors: [String: Int]?, askedAt: Date)?
    private let categoryListRefreshInterval: TimeInterval = 15 * 60

    init(account: CalendarAccount, password: String) throws {
        self.account = account
        self.client = try OWAClient(serverURL: account.serverURL, username: account.email, password: password)
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        let syncID = SyncDiagnostics.syncIDText
        let accountID = String(account.id.uuidString.prefix(8))
        log.info(
            "OWA provider fetch started sync=\(syncID, privacy: .public) account=\(accountID, privacy: .public)"
        )
        let items: [OWACalendarItem]
        do {
            items = try await client.fetchCalendarView(from: start, to: end)
        } catch {
            log.error(
                "OWA provider fetch failed sync=\(syncID, privacy: .public) account=\(accountID, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
            throw error
        }
        log.info(
            "OWA provider fetch complete sync=\(syncID, privacy: .public) account=\(accountID, privacy: .public) rawItems=\(items.count, privacy: .public)"
        )
        // Asked for after the calendar answered, on the session it has just used, so a stale
        // session is renewed by one request only.
        let categoryColors = await refreshedCategoryColors()
        return items.compactMap { mapItem($0, categoryColors: categoryColors) }
    }

    /// The category list, asked for again once `categoryListRefreshInterval` has passed. Its
    /// failure only leaves colours to be guessed: it never fails the sync.
    private func refreshedCategoryColors() async -> [String: Int]? {
        if let categoryList, Date().timeIntervalSince(categoryList.askedAt) < categoryListRefreshInterval {
            return categoryList.colors
        }
        let previous = categoryList?.colors
        do {
            let colors = try await client.categoryColors()
            categoryList = (colors, Date())
            let colored = colors?.values.filter(OutlookCategoryColor.presets.contains).count ?? 0
            log.info("Category list loaded categories=\(colors?.count ?? -1, privacy: .public) colored=\(colored, privacy: .public)")
            DiagnosticLog.event("Calendar CategoryList categories=\(colors.map { String($0.count) } ?? "none") colored=\(colored)")
            return colors
        } catch {
            categoryList = (previous, Date())
            log.error("Category list failed: \(error.localizedDescription, privacy: .public)")
            DiagnosticLog.event("Calendar CategoryList failed: \(error.localizedDescription)")
            return previous
        }
    }

    /// The colours of the meeting's own categories, by their names on the meeting.
    static func categoryColors(of categories: [String], in list: [String: Int]?) -> [String: Int]? {
        guard let list else { return nil }
        var colors: [String: Int] = [:]
        for name in categories {
            if let preset = list[name.lowercased()], OutlookCategoryColor.presets.contains(preset) {
                colors[name] = preset
            }
        }
        return colors
    }

    func validateCredentials() async throws {
        try await client.authenticate()
    }

    func respondToMeeting(_ event: CalendarEvent, action: MeetingResponseAction) async throws {
        guard let changeKey = event.changeKey else { throw OWAError.invalidResponse }
        do {
            try await client.respondToMeeting(itemId: event.id, changeKey: changeKey, action: action)
        } catch OWAError.ewsError(let code) where OWARespondToMeetingPayload.isCancelledMeetingCode(code) {
            throw CalendarProviderError.meetingCancelled
        }
    }

    func respondToCalendarEvent(_ event: CalendarEvent, action: MeetingResponseAction, series: Bool, notes: String, sendResponse: Bool) async throws {
        do {
            try await client.respondToCalendarEvent(
                itemID: event.id, changeKey: event.changeKey, series: series, action: action, notes: notes, sendResponse: sendResponse
            )
        } catch OWAError.ewsError(let code) where OWARespondToMeetingPayload.isCancelledMeetingCode(code) {
            throw CalendarProviderError.meetingCancelled
        }
    }

    func fetchDetails(for event: CalendarEvent) async throws -> CalendarEventDetails {
        try await client.fetchMeetingDetails(itemId: event.id, changeKey: event.changeKey)
    }

    func findPeople(query: String) async throws -> [ResolvedAttendee] {
        try await client.findPeople(query: query)
    }

    func organizationHierarchy(email: String) async throws -> OrgHierarchy? {
        try await client.organizationHierarchy(email: email)
    }

    func personProfile(email: String) async throws -> PersonProfile? {
        try await client.personProfile(email: email)
    }

    func resolveOrganizerSMTPEmail() async throws -> String? {
        try await client.resolveOrganizerSMTPEmail()
    }

    func getUserAvailability(emails: [String], from start: Date, to end: Date) async throws -> [AttendeeAvailability] {
        try await client.getUserAvailabilityInternal(emails: emails, from: start, to: end)
    }

    func createMeeting(
        title: String,
        agenda: RichText,
        location: String,
        start: Date,
        end: Date,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee]
    ) async throws {
        let folderIdentifier = await client.resolvedFolderIdentifier
        do {
            try await client.createCalendarEvent(
                title: title,
                agenda: agenda,
                location: location,
                start: start,
                end: end,
                requiredAttendees: requiredAttendees,
                optionalAttendees: optionalAttendees,
                folderIdentifier: folderIdentifier
            )
        } catch {
            log.error("createMeeting failed: \(error, privacy: .private)")
            throw error
        }
    }

    func removeMeeting(_ event: CalendarEvent, mode: MeetingRemovalMode, message: String) async throws {
        guard event.changeKey != nil else { throw OWAError.invalidResponse }
        do {
            try await client.removeMeeting(itemId: event.id, changeKey: event.changeKey, mode: mode, message: message)
        } catch {
            log.error("removeMeeting failed: \(error, privacy: .private)")
            throw error
        }
    }

    func deleteCancelledSeries(of occurrence: CalendarEvent) async throws -> Bool {
        guard occurrence.seriesID != nil else { return false }
        // A master Exchange will not give is not cancelled: the loaded occurrences are then
        // deleted one by one. A failed sign-in or connection still stops here.
        let cancelled: Bool
        do {
            cancelled = try await client.isSeriesCancelled(occurrenceID: occurrence.id)
        } catch OWAError.ewsError {
            cancelled = false
        }
        guard cancelled else { return false }
        try await client.deleteSeries(occurrenceID: occurrence.id)
        return true
    }

    // MARK: - Mapping

    private func mapItem(_ item: OWACalendarItem, categoryColors list: [String: Int]?) -> CalendarEvent? {
        guard
            let subject = item.Subject,
            let startStr = item.Start,
            let endStr = item.End,
            let startDate = parseDate(startStr),
            let endDate = parseDate(endStr)
        else {
            #if DEBUG
            if let subject = item.Subject {
                appendCalendarMappingDebugLog("[mapItem] dropped: subject='\(subject)' startStr=\(item.Start ?? "nil") endStr=\(item.End ?? "nil")\n")
            }
            #endif
            return nil
        }
        #if DEBUG
        // One-shot dump of the raw start string so we can see what timezone format OWA returns.
        if subject.contains("9:00") || subject.contains("9 утр") {
            appendCalendarMappingDebugLog("[mapItem RAW] subject='\(subject)' startStr='\(startStr)' parsedAsLocal=\(startDate)\n")
        }
        #endif

        let id = item.ItemId?.Id ?? UUID().uuidString
        let identity = Self.identity(of: item)
        let (joinURL, platform) = resolveJoinURL(from: item)

        let requiredNames = item.RequiredAttendees?.attendees.compactMap { $0.Mailbox?.Name } ?? []
        let optionalNames = item.OptionalAttendees?.attendees.compactMap { $0.Mailbox?.Name } ?? []
        let attendees = (requiredNames + optionalNames).filter { !$0.isEmpty }
        let categories = Self.normalizedCategories(from: item)

        return CalendarEvent(
            id: id,
            title: subject,
            startDate: startDate,
            endDate: endDate,
            location: item.Location?.DisplayName,
            bodyPreview: Self.bodyText(from: item).map { stripHTML($0) },
            joinURL: joinURL,
            platform: platform,
            isAllDay: item.IsAllDayEvent ?? false,
            organizer: item.Organizer?.Mailbox?.Name,
            attendees: attendees,
            accountID: account.id,
            isCancelled: item.IsCancelled ?? false,
            isOrganizer: item.IsOrganizer ?? false,
            categories: categories,
            categoryColors: Self.categoryColors(of: categories, in: list),
            responseType: Self.mapResponseType(item.ResponseType, isOrganizer: item.IsOrganizer ?? false),
            changeKey: item.ItemId?.ChangeKey,
            instanceKey: item.InstanceKey,
            icalUID: identity.icalUID,
            seriesID: identity.seriesID,
            isRecurring: identity.isRecurring,
            hasAttachments: item.HasAttachments ?? false
        )
    }

    /// The meeting's identity across mailboxes and calendar systems. `GetCalendarView` carries
    /// no `UID`, but an occurrence's `SeriesId` is the series' Global Object ID, which is that
    /// UID for every occurrence; a one-off meeting gets its UID only with its details.
    static func identity(of item: OWACalendarItem) -> (icalUID: String?, seriesID: String?, isRecurring: Bool) {
        let series = item.SeriesId.flatMap(ExchangeGlobalObjectID.icalUID(fromHex:))
        let uid = item.UID.flatMap(ExchangeGlobalObjectID.icalUID(fromHex:)) ?? series
        return (uid, series, (item.IsRecurring ?? false) || series != nil)
    }

    private func resolveJoinURL(from item: OWACalendarItem) -> (URL?, MeetingPlatform) {
        Self.resolveJoinURL(from: item, using: urlDetector)
    }

    static func resolveJoinURL(from item: OWACalendarItem, using detector: MeetingURLDetector = MeetingURLDetector())
        -> (URL?, MeetingPlatform)
    {
        // 1. Dedicated join URL field — normalize scheme; drop file:// / custom schemes.
        if let urlStr = item.JoinOnlineMeetingUrl, !urlStr.isEmpty,
           let url = MeetingURLOpener.safeURL(fromString: urlStr) {
            return (url, detector.detectPlatform(from: urlStr))
        }

        // 2. Location display name
        let locationText = item.Location?.DisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !locationText.isEmpty {
            if let detected = detector.detect(in: locationText) {
                return (detected.url, detected.platform)
            }
        }

        // 3. Body text fallback
        for body in bodyTexts(from: item) {
            if let detected = detector.detect(in: body) {
                return (detected.url, detected.platform)
            }
        }
        return (nil, .generic)
    }

    private static func bodyText(from item: OWACalendarItem) -> String? {
        bodyTexts(from: item).first
    }

    private static func mapResponseType(_ raw: String?, isOrganizer: Bool) -> MeetingResponseType {
        if isOrganizer { return .organizer }
        switch raw {
        case "Accept":    return .accepted
        case "Tentative": return .tentative
        case "Decline":   return .declined
        case "Organizer": return .organizer
        default:          return .notResponded
        }
    }

    private static func normalizedCategories(from item: OWACalendarItem) -> [String] {
        (item.Categories ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func bodyTexts(from item: OWACalendarItem) -> [String] {
        let candidates: [String?] = [
            item.TextBody?.Value,
            item.UniqueBody?.Value,
            item.Body?.Value,
            item.NormalizedBody?.Value,
            item.Preview,
        ]

        var result: [String] = []
        result.reserveCapacity(candidates.count)
        for candidate in candidates {
            guard let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            result.append(text)
        }
        return result
    }

    // MARK: - Date parsing

    private let dateFormats = [
        "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
    ]

    private func parseDate(_ string: String) -> Date? {
        // /Date(milliseconds)/ or /Date(ms+offset)/
        if string.hasPrefix("/Date(") {
            let inner = string.dropFirst(6)
            let msStr = inner.prefix(while: { $0.isNumber || $0 == "-" })
            if let ms = TimeInterval(msStr) {
                return Date(timeIntervalSince1970: ms / 1000)
            }
        }

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        // OWA answers with an explicit offset; a bare wall time would be in the zone the request
        // header named, so read it in that one.
        fmt.timeZone = OWAServerTimeZone.current.zone

        for format in dateFormats {
            fmt.dateFormat = format
            if let d = fmt.date(from: string) { return d }
        }
        return nil
    }

    private func stripHTML(_ string: String) -> String {
        guard string.contains("<") else { return string }
        guard let re = try? NSRegularExpression(pattern: "<[^>]+>") else { return string }
        let ns = string as NSString
        return re.stringByReplacingMatches(in: string, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#if DEBUG
/// Appends a calendar-mapping trace to the encrypted debug store — never to /tmp, which is
/// world-readable on macOS, and no longer to a cleartext file either.
private func appendCalendarMappingDebugLog(_ line: String) {
    DebugLogLocation.append(line, to: "calendar-mapping.log")
}
#endif

// MARK: - Mail

/// Mail rides the calendar's `OWAClient`: one NTLM session and one CANARY per account.
extension OWACalendarProvider: MailProvider {
    func mailFolders() async throws -> [MailFolder] { try await client.mailFolders() }

    func mailFolderCounts(_ folders: [MailFolderRef]) async throws -> [MailFolder] {
        try await client.mailFolderCounts(folders)
    }

    func mailConversations(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter) async throws -> MailConversationPage {
        try await client.mailConversations(in: folder, cursor: cursor, filter: filter)
    }

    func mailItems(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter, count: Int) async throws -> MailItemPage {
        try await client.mailItems(in: folder, cursor: cursor, filter: filter, count: count)
    }

    func mailThread(conversationID: String, ignoringFolders: [String]) async throws -> MailThread {
        try await client.mailThread(conversationID: conversationID, ignoringFolders: ignoringFolders)
    }

    func mailThreads(conversationIDs: [String], ignoringFolders: [String]) async throws -> [Result<MailThread, MailError>] {
        try await client.mailThreads(conversationIDs: conversationIDs, ignoringFolders: ignoringFolders)
    }

    func mailMessage(_ ref: MailItemRef) async throws -> MailMessage { try await client.mailMessage(ref) }

    func mailAttachment(id: String, maxBytes: Int) async throws -> Data {
        try await client.mailAttachment(id: id, maxBytes: maxBytes)
    }

    func mailAttachmentFile(id: String, to destination: URL) async throws {
        try await client.mailAttachmentFile(id: id, to: destination)
    }

    func mailUpdate(_ targets: [MailItemTarget], _ update: MailItemUpdate) async throws -> [MailItemRef] {
        try await client.mailUpdate(targets, update)
    }

    func mailUpdateEach(_ targets: [MailItemTarget], _ update: MailItemUpdate) async throws -> [Result<MailItemRef, MailError>] {
        try await client.mailUpdateEach(targets, update)
    }

    func mailMoveEach(_ refs: [MailItemRef], to folder: MailFolderRef) async throws -> [Result<MailItemRef, MailError>] {
        try await client.mailMoveEach(refs, to: folder)
    }

    func mailMove(_ refs: [MailItemRef], to folder: MailFolderRef) async throws -> [MailItemRef] {
        try await client.mailMove(refs, to: folder)
    }

    func mailSearch(_ query: MailSearchQuery, offset: Int, count: Int) async throws -> MailSearchPage {
        try await client.mailSearch(query, offset: offset, count: count)
    }

    func mailSearchInOpenSession(_ query: MailSearchQuery, offset: Int, count: Int) async throws -> MailSearchPage? {
        try await client.mailSearchInOpenSession(query, offset: offset, count: count)
    }

    func mailEndSearch() async { await client.mailEndSearch() }

    func mailSend(_ outgoing: MailOutgoing) async throws -> MailItemRef? { try await client.mailSend(outgoing) }
    func mailDraftForReview(_ ref: MailItemRef) async throws -> MailMessage { try await client.mailDraftForReview(ref) }
    func mailSendDraft(_ ref: MailItemRef) async throws { try await client.mailSendDraft(ref) }
    func mailDeleteDraft(_ ref: MailItemRef) async throws { try await client.mailDeleteDraft(ref) }
    func mailAttachFiles(_ files: [MailOutgoingFile], to draft: MailItemRef) async throws -> MailItemRef {
        try await client.attachFiles(files, to: draft)
    }
}
