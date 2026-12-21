import Foundation
import os.log

/// An open OWA search session: `ExecuteSearch` pages through results within one.
struct OWAMailSearchSession: Sendable {
    let id: String
    let scope: MailSearchScope

    /// How a search page may use the session.
    enum Use: Sendable {
        /// A new search: always a new session (its filters are counted for this query).
        case fresh
        /// The next page: the open session, or a new one when there is none for the scope.
        case openOrNew
        /// Only the open session: never one more request to start a session.
        case openOnly
    }

    enum Decision: Equatable, Sendable {
        case reuse
        case start
        case unavailable
    }

    static func decision(current: OWAMailSearchSession?, scope: MailSearchScope, use: Use) -> Decision {
        let open = current?.scope == scope
        switch use {
        case .fresh: return .start
        case .openOrNew: return open ? .reuse : .start
        case .openOnly: return open ? .reuse : .unavailable
        }
    }
}

/// Mail over the same session as the calendar: OWA JSON (`service.svc`) for reading and for
/// state changes in the user's own mailbox, EWS SOAP for anything that leaves it.
/// Formats: docs/superpowers/specs/2026-10-17-mail-design.md.
extension OWAClient {
    /// Largest attachment fetched into memory (for MCP clients). The mail window downloads
    /// files to disk instead (`mailAttachmentFile`), with no limit of its own.
    static let mailAttachmentLimit = 150 * 1024 * 1024

    #if DEBUG
    private nonisolated static let mailTraceName = "mail.log"

    private nonisolated func mailTrace(_ message: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        DebugLogLocation.append("[\(f.string(from: Date()))] \(message)\n", to: Self.mailTraceName)
    }
    #endif

    // MARK: - Transport

    /// One `service.svc` call with the JSON body in the POST body (as `FindPeople` and
    /// `GetCalendarEvent` already do), re-authenticating once on a stale session.
    ///
    /// - Parameter mayRepeat: whether a request dropped by the connection may be sent again, as
    ///   in `ewsCall`: `false` for anything that sends mail.
    ///
    /// - Parameter rawContent: bytes put in place of `OWAMailPayloads.attachmentContentMarker`
    ///   as they are (a file's base64), so they are never escaped character by character.
    func mailServiceCall(
        action: String, payload: [String: Any], mayRepeat: Bool = true, uncertainAsMail: Bool = true,
        rawContent: Data? = nil, attempt: Int = 0
    ) async throws -> Data {
        let canary = try await ensureCanary()
        try Task.checkCancellation()

        guard var components = URLComponents(url: try url("/owa/service.svc"), resolvingAgainstBaseURL: false) else {
            throw OWAError.invalidURL("/owa/service.svc")
        }
        components.queryItems = [
            URLQueryItem(name: "action", value: action),
            URLQueryItem(name: "EP", value: "1"),
            URLQueryItem(name: "ID", value: "-\(Int.random(in: 100...999))"),
            URLQueryItem(name: "AC", value: "1"),
        ]
        guard let serviceURL = components.url else { throw OWAError.invalidURL("/owa/service.svc") }

        let body = Self.insertingRawContent(rawContent, into: Data(Self.serializeJSONTypeFirst(payload).utf8))
        // Pictures make a request megabytes long: time to upload them at a slow ~50 KB/s.
        var request = URLRequest(url: serviceURL, timeoutInterval: max(30, Double(body.count) / 50_000))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(canary, forHTTPHeaderField: "X-OWA-CANARY")
        request.setValue(action, forHTTPHeaderField: "Action")
        request.setValue(action, forHTTPHeaderField: "X-OWA-ActionName")
        request.setValue("1", forHTTPHeaderField: "X-OWA-Attempt")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forHTTPHeaderField: "Origin")
        let correlationID = Self.makeCorrelationId()
        request.setValue(correlationID, forHTTPHeaderField: "X-OWA-CorrelationId")
        request.setValue(correlationID, forHTTPHeaderField: "client-request-id")
        request.setValue(Self.iso8601Millis(Date()), forHTTPHeaderField: "X-OWA-ClientBegin")
        addCommonHeaders(&request)

        let started = Date()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = mayRepeat ? try await sessionDataAllowingStaleReconnect(for: request) : try await fetchData(request)
        } catch let urlErr as URLError where !mayRepeat && Self.mayHaveReachedServer(urlErr) {
            DiagnosticLog.event("OWA \(action) URLError \(urlErr.code.rawValue): outcome unknown, not repeated")
            if uncertainAsMail { throw MailError.sendUncertain }
            throw urlErr
        }
        guard let http = response as? HTTPURLResponse else { throw OWAError.invalidResponse }
        let durationMS = Int(Date().timeIntervalSince(started) * 1000)
        log.info("OWA mail request action=\(action, privacy: .public) status=\(http.statusCode, privacy: .public) bytes=\(data.count, privacy: .public) durationMs=\(durationMS, privacy: .public)")
        #if DEBUG
        mailTrace("\(action) status=\(http.statusCode) bytes=\(data.count) ms=\(durationMS)")
        // The last answer per action, encrypted like every other trace; overwritten each time.
        DebugLogLocation.write(data, to: "mail-\(action.lowercased())-last.json")
        #endif

        if OWAError.isSessionStaleStatus(http.statusCode) {
            canaryToken = nil
            guard attempt < 1 else { throw OWAError.httpError(http.statusCode, "\(action) auth retry exhausted") }
            try await authenticate()
            return try await mailServiceCall(
                action: action, payload: payload, mayRepeat: mayRepeat, uncertainAsMail: uncertainAsMail,
                rawContent: rawContent, attempt: attempt + 1
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data.prefix(300), encoding: .utf8) ?? ""
            log.warning("OWA mail request failed action=\(action, privacy: .public) status=\(http.statusCode, privacy: .public) responseKind=\(OWAError.diagnosticResponseKind(from: message), privacy: .public)")
            throw OWAError.httpError(http.statusCode, message)
        }
        return data
    }

    private func folderJSON(_ folder: MailFolderRef) -> [String: Any] {
        switch folder {
        case .distinguished(let name): OWAMailPayloads.distinguishedFolderID(name)
        case .id(let id): OWAMailPayloads.folderID(id)
        }
    }

    // MARK: - Folders

    func mailFolders() async throws -> [MailFolder] {
        do {
            let data = try await sessionData()
            let json = try JSONSerialization.jsonObject(with: data)
            let tree = (json as? [String: Any])?["findFolders"] ?? json
            let folders = OWAMailParsers.folders(in: tree)
            if folders.contains(where: { $0.distinguished == .inbox }) { return folders }
            log.warning("sessiondata returned no inbox; falling back to GetFolder")
        } catch let error as OWAError where OWAError.isAuthError(error) {
            throw error
        } catch {
            log.warning("sessiondata failed (\(error.localizedDescription, privacy: .private)); falling back to GetFolder")
        }
        // The system folders alone, by distinguished name.
        let system: [MailDistinguishedFolder] = [.inbox, .drafts, .sentitems, .deleteditems, .junkemail, .archive]
        var result: [MailFolder] = []
        for name in system {
            // One per request: a mailbox without `archive` fails the whole batch otherwise.
            let payload = OWAMailPayloads.getFolder(folders: [OWAMailPayloads.distinguishedFolderID(name)], withNames: true, timeZoneID: windowsTimezoneID())
            let data: Data
            do {
                data = try await mailServiceCall(action: "GetFolder", payload: payload)
            } catch {
                // Only a folder this mailbox lacks is skipped. Sign-in, certificate and login-host
                // errors go up: swallowed, every iteration would sign in again (one more bad
                // password attempt each) and the breaker would never see why.
                if Self.isFolderLevelError(error) { continue }
                throw error
            }
            guard let json = try? OWAMailParsers.json(data),
                  let folder = OWAMailParsers.folders(in: json).first else { continue }
            result.append(MailFolder(
                id: folder.id, distinguishedID: name.rawValue,
                displayName: folder.displayName.isEmpty ? name.rawValue : folder.displayName,
                parentID: nil, unreadCount: folder.unreadCount, totalCount: folder.totalCount, childFolderCount: folder.childFolderCount
            ))
        }
        guard !result.isEmpty else { throw OWAError.invalidResponse }
        return result
    }

    /// An error about one folder (missing in this mailbox, refused by the server), not about the
    /// session or the connection.
    static func isFolderLevelError(_ error: Error) -> Bool {
        if OWAError.isAuthError(error) { return false }
        switch error as? OWAError {
        case .httpError(let code, _): return code != 449 && code < 500
        case .invalidResponse: return true
        default:
            if case .blocked = error as? MailError { return false }
            return error is MailError
        }
    }

    /// `sessiondata.ashx`: the session bootstrap the OWA page loads first. Its `findFolders`
    /// part is the whole folder tree with counts.
    private func sessionData(attempt: Int = 0) async throws -> Data {
        let canary = try await ensureCanary()
        var request = URLRequest(url: try url("/owa/sessiondata.ashx?appcacheclient=0"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = Data()
        request.setValue(canary, forHTTPHeaderField: "X-OWA-CANARY")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        addCommonHeaders(&request)
        let (data, response) = try await sessionDataAllowingStaleReconnect(for: request)
        guard let http = response as? HTTPURLResponse else { throw OWAError.invalidResponse }
        log.info("OWA sessiondata status=\(http.statusCode, privacy: .public) bytes=\(data.count, privacy: .public)")
        if OWAError.isSessionStaleStatus(http.statusCode) {
            canaryToken = nil
            guard attempt < 1 else { throw OWAError.httpError(http.statusCode, "sessiondata auth retry exhausted") }
            try await authenticate()
            return try await sessionData(attempt: attempt + 1)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OWAError.httpError(http.statusCode, String(data: data.prefix(300), encoding: .utf8) ?? "")
        }
        return data
    }

    func mailFolderCounts(_ folders: [MailFolderRef]) async throws -> [MailFolder] {
        guard !folders.isEmpty else { return [] }
        let payload = OWAMailPayloads.getFolder(folders: folders.map(folderJSON), withNames: false, timeZoneID: windowsTimezoneID())
        let data = try await mailServiceCall(action: "GetFolder", payload: payload)
        return OWAMailParsers.folders(in: try OWAMailParsers.json(data))
    }

    // MARK: - Lists and reading

    func mailConversations(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter) async throws -> MailConversationPage {
        let payload = OWAMailPayloads.findConversation(
            folder: folderJSON(folder), cursor: cursor, filter: filter, sentItems: folder.isSentItems, timeZoneID: windowsTimezoneID()
        )
        let data = try await mailServiceCall(action: "FindConversation", payload: payload)
        return try OWAMailParsers.conversationPage(data, requested: OWAMailPayloads.pageSize)
    }

    func mailItems(in folder: MailFolderRef, cursor: MailListCursor, filter: MailListFilter, count: Int) async throws -> MailItemPage {
        let payload = OWAMailPayloads.findItem(folder: folderJSON(folder), cursor: cursor, filter: filter, count: count, timeZoneID: windowsTimezoneID())
        let data = try await mailServiceCall(action: "FindItem", payload: payload)
        return try OWAMailParsers.itemPage(data)
    }

    func mailThread(conversationID: String, ignoringFolders: [String]) async throws -> MailThread {
        let payload = OWAMailPayloads.getConversationItems(
            conversationID: conversationID, foldersToIgnore: ignoringFolders, timeZoneID: windowsTimezoneID()
        )
        let data = try await mailServiceCall(action: "GetConversationItems", payload: payload)
        return try OWAMailParsers.thread(data, conversationID: conversationID)
    }

    /// Conversations for a read mark (`set_mail_read`): only which messages they hold matters,
    /// so the one body each carries is cut short.
    func mailThreads(conversationIDs: [String], ignoringFolders: [String]) async throws -> [Result<MailThread, MailError>] {
        guard !conversationIDs.isEmpty else { return [] }
        let payload = OWAMailPayloads.getConversationItems(
            conversationIDs: conversationIDs, foldersToIgnore: ignoringFolders,
            maximumBodySize: OWAMailPayloads.markingBodySize, timeZoneID: windowsTimezoneID()
        )
        let data = try await mailServiceCall(action: "GetConversationItems", payload: payload)
        return try OWAMailParsers.threads(data, conversationIDs: conversationIDs)
    }

    func mailMessage(_ ref: MailItemRef) async throws -> MailMessage {
        let data = try await mailServiceCall(action: "GetItem", payload: OWAMailPayloads.getItem(ref, timeZoneID: windowsTimezoneID()))
        guard let message = try OWAMailParsers.messages(data).first else { throw MailError.notFound }
        return message
    }

    /// Downloads an attachment. The URL carries the CANARY, so it is never logged.
    func mailAttachment(id: String, maxBytes: Int, attempt: Int = 0) async throws -> Data {
        let request = try await attachmentRequest(id: id)
        let (data, response) = try await sessionDataAllowingStaleReconnect(for: request)
        guard let http = response as? HTTPURLResponse else { throw OWAError.invalidResponse }
        log.info("OWA attachment status=\(http.statusCode, privacy: .public) bytes=\(data.count, privacy: .public)")
        if OWAError.isSessionStaleStatus(http.statusCode) {
            canaryToken = nil
            guard attempt < 1 else { throw OWAError.httpError(http.statusCode, "GetFileAttachment auth retry exhausted") }
            try await authenticate()
            return try await mailAttachment(id: id, maxBytes: maxBytes, attempt: attempt + 1)
        }
        guard (200..<300).contains(http.statusCode) else { throw OWAError.httpError(http.statusCode, "GetFileAttachment") }
        guard data.count <= maxBytes else { throw MailError.tooLarge(data.count) }
        return data
    }

    /// Downloads an attachment straight into `destination`, replacing a file there, without
    /// holding it in memory: for files of any size the server gives out.
    func mailAttachmentFile(id: String, to destination: URL, attempt: Int = 0) async throws {
        let request = try await attachmentRequest(id: id)
        let (file, response) = try await sessionFileAllowingStaleReconnect(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse else { throw OWAError.invalidResponse }
        log.info("OWA attachment file status=\(http.statusCode, privacy: .public)")
        if OWAError.isSessionStaleStatus(http.statusCode) {
            canaryToken = nil
            guard attempt < 1 else { throw OWAError.httpError(http.statusCode, "GetFileAttachment auth retry exhausted") }
            try await authenticate()
            return try await mailAttachmentFile(id: id, to: destination, attempt: attempt + 1)
        }
        guard (200..<300).contains(http.statusCode) else { throw OWAError.httpError(http.statusCode, "GetFileAttachment") }
        try MailAttachmentPlacement.place(file, at: destination)
    }

    private func attachmentRequest(id: String) async throws -> URLRequest {
        let canary = try await ensureCanary()
        guard var components = URLComponents(url: try url("/owa/service.svc/s/GetFileAttachment"), resolvingAgainstBaseURL: false) else {
            throw OWAError.invalidURL("GetFileAttachment")
        }
        components.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "X-OWA-CANARY", value: canary)]
        // `+` and `/` are base64 in the id: `URLComponents` leaves `+`, which the server would read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let attachmentURL = components.url else { throw OWAError.invalidURL("GetFileAttachment") }
        // An idle timeout, not one for the whole download: a large file may take minutes.
        var request = URLRequest(url: attachmentURL, timeoutInterval: 60)
        request.httpMethod = "GET"
        addCommonHeaders(&request)
        return request
    }

    // MARK: - Changes in the user's own mailbox

    func mailUpdate(_ targets: [MailItemTarget], _ update: MailItemUpdate) async throws -> [MailItemRef] {
        guard !targets.isEmpty else { return [] }
        let data = try await mailServiceCall(action: "UpdateItem", payload: OWAMailPayloads.updateItems(targets, update: update, timeZoneID: windowsTimezoneID()))
        let updated = try OWAMailParsers.updatedRefs(data)
        return updated.count == targets.count ? updated : targets.map(\.ref)
    }

    func mailUpdateEach(_ targets: [MailItemTarget], _ update: MailItemUpdate) async throws -> [Result<MailItemRef, MailError>] {
        guard !targets.isEmpty else { return [] }
        let data = try await mailServiceCall(action: "UpdateItem", payload: OWAMailPayloads.updateItems(targets, update: update, timeZoneID: windowsTimezoneID()))
        return try OWAMailParsers.updateResults(data, targets: targets.map(\.ref))
    }

    func mailMoveEach(_ refs: [MailItemRef], to folder: MailFolderRef) async throws -> [Result<MailItemRef, MailError>] {
        guard !refs.isEmpty else { return [] }
        let data = try await mailServiceCall(action: "MoveItem", payload: OWAMailPayloads.moveItems(refs, to: folderJSON(folder), timeZoneID: windowsTimezoneID()))
        return try OWAMailParsers.moveResults(data, count: refs.count)
    }

    func mailMove(_ refs: [MailItemRef], to folder: MailFolderRef) async throws -> [MailItemRef] {
        guard !refs.isEmpty else { return [] }
        let data = try await mailServiceCall(action: "MoveItem", payload: OWAMailPayloads.moveItems(refs, to: folderJSON(folder), timeZoneID: windowsTimezoneID()))
        return try OWAMailParsers.updatedRefs(data)
    }

    // MARK: - Search

    /// Runs a search page inside a session for the query's scope, opening one when needed.
    /// The search history OWA keeps in the mailbox (`UpdateUserConfiguration`) is not touched.
    func mailSearch(_ query: MailSearchQuery, offset: Int, count: Int) async throws -> MailSearchPage {
        guard let page = try await mailSearchPage(query, offset: offset, count: count, use: offset == 0 ? .fresh : .openOrNew) else {
            throw OWAError.invalidResponse
        }
        return page
    }

    /// A page of `query` in the session open for its scope: one request, or `nil` without one
    /// when no session is open for that scope.
    func mailSearchInOpenSession(_ query: MailSearchQuery, offset: Int, count: Int) async throws -> MailSearchPage? {
        try await mailSearchPage(query, offset: offset, count: count, use: .openOnly)
    }

    private func mailSearchPage(_ query: MailSearchQuery, offset: Int, count: Int, use: OWAMailSearchSession.Use) async throws -> MailSearchPage? {
        let zone = windowsTimezoneID()
        switch OWAMailSearchSession.decision(current: mailSearchSession, scope: query.scope, use: use) {
        case .unavailable:
            return nil
        case .reuse:
            break
        case .start:
            await mailEndSearch()
            let sessionID = UUID().uuidString.lowercased()
            _ = try await mailServiceCall(
                action: "StartSearchSession",
                payload: OWAMailPayloads.startSearchSession(sessionID: sessionID, scope: query.scope, timeZoneID: zone)
            )
            mailSearchSession = OWAMailSearchSession(id: sessionID, scope: query.scope)
        }
        guard let session = mailSearchSession else { throw OWAError.invalidResponse }
        let payload = OWAMailPayloads.executeSearch(
            sessionID: session.id, query: query, offset: offset, count: count, calendar: AppTimeZone.calendar, timeZoneID: zone
        )
        let data = try await mailServiceCall(action: "ExecuteSearch", payload: payload)
        var page = try OWAMailParsers.searchPage(data, offset: offset)
        page.sessionID = session.id
        return page
    }

    func mailEndSearch() async {
        guard let session = mailSearchSession else { return }
        mailSearchSession = nil
        _ = try? await mailServiceCall(
            action: "EndSearchSession",
            payload: OWAMailPayloads.endSearchSession(sessionID: session.id, timeZoneID: windowsTimezoneID())
        )
    }

    // MARK: - Sending (OWA JSON, EWS when the server refuses it)

    /// `CreateItem` through EWS. Used for drafts: sending goes draft → review → `mailSendDraft`.
    /// A save that is dropped and repeated at worst leaves a second draft, never a second email;
    /// an outright send (`send == true`) is never repeated automatically.
    func mailSend(_ outgoing: MailOutgoing) async throws -> MailItemRef? {
        do {
            return try await createMessage(outgoing)
        } catch OWAError.ewsError("ErrorStaleObject") where outgoing.reference != nil {
            // The original changed after the reply window took it (marked read, flagged, a
            // reply in another client): Exchange refuses a reply to an older version and creates
            // nothing. Once more against its current change key.
            let current = try await mailMessage(MailItemRef(id: outgoing.reference!.id, changeKey: nil)).ref
            DiagnosticLog.event("Mail CreateItem stale reference, retrying with the current change key")
            var retry = outgoing
            retry.reference = current
            return try await createMessage(retry)
        }
    }

    /// With pasted pictures or files the message is always saved first, they are attached to the
    /// draft and only then is it sent: a reply or a forward cannot carry them in `CreateItem`.
    private func createMessage(_ outgoing: MailOutgoing) async throws -> MailItemRef? {
        guard outgoing.attachmentBytes <= MailOutgoing.maxAttachmentBytes,
              outgoing.attachments.allSatisfy({ $0.data.count <= MailOutgoing.maxFileBytes })
        else { throw MailError.messageTooLarge }
        var draft = outgoing
        if outgoing.needsDraftFirst { draft.send = false }
        let created = try await preferringOWA("Mail CreateItem") {
            let json = try await mailSendingCall(
                action: "CreateItem",
                payload: OWAMailPayloads.createMessageJSON(draft, timeZoneID: windowsTimezoneID()),
                mayRepeat: !draft.send,
                note: "kind=\(outgoing.kind.rawValue) send=\(draft.send) to=\(outgoing.to.count) cc=\(outgoing.cc.count) images=\(outgoing.inlineImages.count)"
            )
            return OWAMailParsers.createdItemRef(fromJSON: json)
        } ews: {
            let body = try await ewsCall(
                action: "CreateItem",
                soap: OWAMailPayloads.createMessageSOAP(draft),
                mayRepeat: !draft.send,
                note: "kind=\(outgoing.kind.rawValue) send=\(draft.send) to=\(outgoing.to.count) cc=\(outgoing.cc.count) images=\(outgoing.inlineImages.count)"
            )
            return OWAMailParsers.createdItemRef(fromSOAP: body)
        }
        if !draft.send, let created { draftKinds[created.id] = outgoing.kind }
        guard outgoing.needsDraftFirst else { return created }
        guard let created else { throw MailError.serverError("no draft id") }
        var ref = created
        do {
            if !outgoing.removedOriginalAttachments.isEmpty {
                ref = try await removeOriginalAttachments(outgoing.removedOriginalAttachments, from: ref)
            }
            if !outgoing.inlineImages.isEmpty {
                ref = try await attachInlineImages(outgoing.inlineImages, to: ref)
            }
            if !outgoing.attachments.isEmpty {
                ref = try await attachFiles(outgoing.attachments, to: ref)
            }
        } catch {
            // A draft without its pictures or files would go out incomplete: it goes, and the
            // user retries.
            try? await mailDeleteDraft(created)
            throw error
        }
        if outgoing.send {
            try await mailSendDraft(ref)
            return nil
        }
        return ref
    }

    /// Attaches files to a saved draft, one request per file. Never repeated after a lost
    /// answer: a file attached twice would reach the recipients twice. Returns the draft with
    /// its latest change key.
    func attachFiles(_ files: [MailOutgoingFile], to draft: MailItemRef) async throws -> MailItemRef {
        var ref = draft
        // NTLM on a fresh connection answers the first request with a 401 and may make the
        // client send the body again: a cheap request first, so the upload rides an
        // authenticated connection.
        if files.contains(where: { $0.data.count > 1_000_000 }) {
            _ = try? await mailServiceCall(action: "GetItem", payload: OWAMailPayloads.getItem(MailItemRef(id: draft.id, changeKey: nil), timeZoneID: windowsTimezoneID()))
        }
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            ref = try await attachFile(file, to: ref, note: "file \(index + 1)/\(files.count) bytes=\(file.data.count)")
        }
        return ref
    }

    private func attachFile(_ file: MailOutgoingFile, to draft: MailItemRef, note: String) async throws -> MailItemRef {
        let parent = MailItemRef(id: draft.id, changeKey: nil)
        let content = file.data.base64EncodedData()
        let updated: MailItemRef?
        do {
            updated = try await preferringOWA("Mail CreateAttachment") {
                let json = try await owaChangeCall(
                    action: "CreateAttachment",
                    payload: OWAMailPayloads.createFileAttachmentJSON(parent: parent, file: file, timeZoneID: windowsTimezoneID()),
                    mayRepeat: false, note: note, rawContent: content
                )
                return OWAMailParsers.attachmentRootItemRef(fromJSON: json)
            } ews: {
                let body = try await ewsCall(
                    action: "CreateAttachment",
                    soap: OWAMailPayloads.createFileAttachmentSOAP(parent: parent, file: file),
                    mayRepeat: false, note: note, rawContent: content
                )
                return OWAMailParsers.attachmentRootItemRef(fromSOAP: body)
            }
        } catch MailError.sendUncertain {
            // Only an upload broke, nothing was sent: the caller deletes the draft.
            throw URLError(.networkConnectionLost)
        } catch {
            if Self.isMessageTooLarge(error) { throw MailError.messageTooLarge }
            throw error
        }
        if let updated { return updated }
        return try await mailMessage(MailItemRef(id: draft.id, changeKey: nil)).ref
    }

    /// The server's ways of saying a request or a message is too big.
    static func isMessageTooLarge(_ error: Error) -> Bool {
        switch error {
        case OWAError.httpError(413, _):
            return true
        case OWAError.httpError(let status, let message) where status >= 400:
            return message.localizedCaseInsensitiveContains("Maximum request length exceeded")
                || message.localizedCaseInsensitiveContains("ErrorMessageSizeExceeded")
                || message.localizedCaseInsensitiveContains("Request Entity Too Large")
        case OWAError.ewsError(let code):
            return code == "ErrorMessageSizeExceeded" || code == "ErrorAttachmentSizeLimitExceeded"
        default:
            return false
        }
    }

    /// Takes off a forward's draft the copies of the original's attachments the user removed.
    /// Throws when one of them cannot be told apart in the draft: sending would leak it.
    private func removeOriginalAttachments(_ removed: [MailAttachmentInfo], from draft: MailItemRef) async throws -> MailItemRef {
        let current = try await mailDraftForReview(draft)
        guard let ids = OWAMailPayloads.matchingAttachments(removed, in: current.attachments) else {
            DiagnosticLog.event("Mail DeleteAttachment: no match, removed=\(removed.count) draft=\(current.attachments.count)")
            throw MailError.removedAttachmentNotFound
        }
        guard !ids.isEmpty else { return current.ref }
        let updated = try await preferringOWA("Mail DeleteAttachment") {
            let json = try await owaChangeCall(
                action: "DeleteAttachment",
                payload: OWAMailPayloads.deleteAttachmentsJSON(ids, timeZoneID: windowsTimezoneID()),
                mayRepeat: true, note: "count=\(ids.count)"
            )
            return OWAMailParsers.attachmentRootItemRef(fromJSON: json)
        } ews: {
            let body = try await ewsCall(
                action: "DeleteAttachment", soap: OWAMailPayloads.deleteAttachmentsSOAP(ids), mayRepeat: true, note: "count=\(ids.count)"
            )
            return OWAMailParsers.attachmentRootItemRef(fromSOAP: body)
        }
        if let updated { return updated }
        return try await mailMessage(MailItemRef(id: draft.id, changeKey: nil)).ref
    }

    /// Repeating it is harmless at worst (a picture attached twice to an unsent draft).
    private func attachInlineImages(_ images: [MailInlineImage], to draft: MailItemRef) async throws -> MailItemRef {
        // No change key: a repeat after a lost answer would be refused as stale.
        let parent = MailItemRef(id: draft.id, changeKey: nil)
        let note = "count=\(images.count) bytes=\(images.reduce(0) { $0 + $1.data.count })"
        let updated = try await preferringOWA("Mail CreateAttachment") {
            let json = try await mailSendingCall(
                action: "CreateAttachment",
                payload: OWAMailPayloads.createInlineAttachmentsJSON(parent: parent, images: images, timeZoneID: windowsTimezoneID()),
                mayRepeat: true,
                note: note
            )
            return OWAMailParsers.attachmentRootItemRef(fromJSON: json)
        } ews: {
            let body = try await ewsCall(
                action: "CreateAttachment",
                soap: OWAMailPayloads.createInlineAttachmentsSOAP(parent: parent, images: images),
                mayRepeat: true,
                note: note
            )
            return OWAMailParsers.attachmentRootItemRef(fromSOAP: body)
        }
        guard let updated else {
            // Without the new change key `SendItem` would be refused as stale.
            return try await mailMessage(MailItemRef(id: draft.id, changeKey: nil)).ref
        }
        return updated
    }

    /// The draft as Exchange holds it, every recipient included: what will actually be sent.
    func mailDraftForReview(_ ref: MailItemRef) async throws -> MailMessage {
        let payload = OWAMailPayloads.getItem(ref, timeZoneID: windowsTimezoneID(), allRecipients: true)
        let data = try await mailServiceCall(action: "GetItem", payload: payload)
        guard let message = try OWAMailParsers.messages(data).first else { throw MailError.notFound }
        return message
    }

    /// Sends a reviewed draft. Never repeated after a broken connection: Exchange may already
    /// have sent it, so that is reported as uncertain instead of risking a second copy.
    func mailSendDraft(_ ref: MailItemRef) async throws {
        try await preferringOWA("Mail SendItem") {
            _ = try await mailSendingCall(
                action: "UpdateItem",
                payload: OWAMailPayloads.sendDraftJSON(ref, kind: draftKinds[ref.id], timeZoneID: windowsTimezoneID()),
                mayRepeat: false,
                note: "send draft"
            )
            draftKinds[ref.id] = nil
        } ews: {
            _ = try await ewsCall(action: "SendItem", soap: OWAMailPayloads.sendItemSOAP(ref), mayRepeat: false, note: "")
        }
    }

    func mailDeleteDraft(_ ref: MailItemRef) async throws {
        draftKinds[ref.id] = nil
        try await preferringOWA("Mail DeleteItem") {
            _ = try await mailSendingCall(
                action: "DeleteItem", payload: OWAMailPayloads.deleteDraftJSON(ref, timeZoneID: windowsTimezoneID()), mayRepeat: true, note: "draft"
            )
        } ews: {
            _ = try await ewsCall(action: "DeleteItem", soap: OWAMailPayloads.deleteItemSOAP(ref), mayRepeat: true, note: "")
        }
    }

    /// One request that changes something through OWA JSON, answering like `ewsCall`: an error
    /// Exchange reports is `OWAError.ewsError(code)`, so callers treat both paths alike
    /// (`ErrorStaleObject` above, `MCPToolError`), and codes in `acceptedCodes` are answers.
    ///
    /// - Parameter mayRepeat: as in `mailServiceCall`. A request that is not repeated and may have
    ///   reached the server fails as `MailError.sendUncertain` for mail, as the `URLError` itself
    ///   for anything else (`area`).
    func owaChangeCall(
        action: String, payload: [String: Any], mayRepeat: Bool, note: String, area: String = "Mail",
        acceptedCodes: Set<String> = [], rawContent: Data? = nil
    ) async throws -> Any {
        log.info("OWA \(area, privacy: .public) \(action, privacy: .public) \(note, privacy: .public)")
        let data = try await mailServiceCall(
            action: action, payload: payload, mayRepeat: mayRepeat, uncertainAsMail: area == "Mail", rawContent: rawContent
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw OWAError.invalidResponse }
        let code = OWAMailParsers.errorCode(in: json)
        DiagnosticLog.event("\(area) \(action) via OWA code=\(code ?? "NoError")")
        if let code, !acceptedCodes.contains(code) { throw OWAError.ewsError(code) }
        return json
    }

    private func mailSendingCall(action: String, payload: [String: Any], mayRepeat: Bool, note: String) async throws -> Any {
        try await owaChangeCall(action: action, payload: payload, mayRepeat: mayRepeat, note: note)
    }

    /// One EWS SOAP call on the shared NTLM session.
    ///
    /// - Parameter mayRepeat: whether a request dropped by the connection may be sent again.
    ///   Only for requests whose repetition is harmless; a 401/440 is always retried once, as the
    ///   server answered it without acting on it.
    /// - Parameter area: what the call is for in the logs ("Mail", "Meeting").
    /// - Parameter acceptedCodes: error codes that are an answer rather than a failure, returned
    ///   with the body (`ErrorNameResolutionNoResults` for ResolveNames).
    func ewsCall(
        action: String, soap: String, mayRepeat: Bool, note: String, area: String = "Mail",
        acceptedCodes: Set<String> = [], rawContent: Data? = nil, attempt: Int = 0
    ) async throws -> String {
        let requestBody = Self.insertingRawContent(rawContent, into: Data(soap.utf8))
        // Pictures make a request megabytes long: time to upload them at a slow ~50 KB/s.
        var request = URLRequest(url: try url("/EWS/Exchange.asmx"), timeoutInterval: max(30, Double(requestBody.count) / 50_000))
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("\"http://schemas.microsoft.com/exchange/services/2006/messages/\(action)\"", forHTTPHeaderField: "SOAPAction")
        addCommonHeaders(&request)
        request.httpBody = requestBody
        log.info("EWS \(area, privacy: .public) \(action, privacy: .public) \(note, privacy: .public) bytes=\(requestBody.count, privacy: .public)")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = mayRepeat ? try await sessionDataAllowingStaleReconnect(for: request) : try await fetchData(request)
        } catch let urlErr as URLError where mayRepeat && urlErr.code == .networkConnectionLost && attempt < 1 {
            DiagnosticLog.event("\(area) \(action) URLError \(urlErr.code.rawValue), re-authenticating")
            try await authenticate()
            return try await ewsCall(action: action, soap: soap, mayRepeat: mayRepeat, note: note, area: area, acceptedCodes: acceptedCodes, rawContent: rawContent, attempt: attempt + 1)
        } catch let urlErr as URLError where !mayRepeat && Self.mayHaveReachedServer(urlErr) {
            DiagnosticLog.event("\(area) \(action) URLError \(urlErr.code.rawValue): outcome unknown, not repeated")
            throw MailError.sendUncertain
        }
        guard let http = response as? HTTPURLResponse else { throw OWAError.invalidResponse }
        if OWAError.isSessionStaleStatus(http.statusCode) {
            guard attempt < 1 else { throw OWAError.httpError(http.statusCode, "EWS \(area) \(action) auth retry exhausted") }
            try await authenticate()
            return try await ewsCall(action: action, soap: soap, mayRepeat: mayRepeat, note: note, area: area, acceptedCodes: acceptedCodes, rawContent: rawContent, attempt: attempt + 1)
        }
        let body = String(data: data, encoding: .utf8) ?? ""
        guard (200..<300).contains(http.statusCode) else {
            log.error("EWS \(area, privacy: .public) \(action, privacy: .public) HTTP \(http.statusCode, privacy: .public)")
            throw OWAError.httpError(http.statusCode, String(body.prefix(600)))
        }
        let code = Self.extractEWSResponseCode(from: body)
        log.info("EWS \(area, privacy: .public) \(action, privacy: .public) responseCode=\(code ?? "nil", privacy: .public)")
        DiagnosticLog.event("\(area) \(action) code=\(code ?? "nil")")
        guard code == "NoError" || code.map(acceptedCodes.contains) == true else { throw OWAError.ewsError(code ?? "UnknownError") }
        return body
    }

    /// A failure after which the request may have been processed: the bytes went out and the
    /// answer did not come back. Failures before any connection (no network, DNS, TLS refusal)
    /// mean the server never saw it.
    static func mayHaveReachedServer(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
             .appTransportSecurityRequiresSecureConnection, .userAuthenticationRequired:
            return false
        default:
            return true
        }
    }
}

/// Puts a downloaded attachment where the user asked for it.
enum MailAttachmentPlacement {
    /// Moves `file` to `destination` with ordinary permissions (a download's temporary file is
    /// owner-only). A file already there stays until the new one is in place: the download is
    /// first moved to the destination's volume, then swapped in.
    static func place(_ file: URL, at destination: URL) throws {
        let files = FileManager.default
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        guard files.fileExists(atPath: destination.path) else {
            try files.moveItem(at: file, to: destination)
            return
        }
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent)
        try files.moveItem(at: file, to: staged)
        _ = try files.replaceItemAt(destination, withItemAt: staged, options: .usingNewMetadataOnly)
    }
}
