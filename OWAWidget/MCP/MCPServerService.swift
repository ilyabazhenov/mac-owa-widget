import Foundation
import OWAWidgetMCPShared
import UserNotifications

/// Owns the MCP socket for the app's lifetime and publishes its state to the settings tab.
///
/// The listener runs whenever the app runs, even with the feature off: a disabled server answers
/// every tool call with "turned off in Settings", which is the only way a user looking at an MCP
/// client can learn where the switch is. It never returns calendar data while disabled.
@MainActor
final class MCPServerService: ObservableObject {
    static let shared = MCPServerService()
    /// After an unanswered question the client gets "waiting for the user" without a new panel
    /// for this long: a widget that polls every minute must not reopen it every minute.
    static let unansweredQuestionCooldown: TimeInterval = 10 * 60
    static let journalLimit = 50

    enum Status: Equatable {
        case stopped
        case listening
        case unavailable(String)
    }

    struct JournalEntry: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let tool: String
        let client: String?
        let isError: Bool
    }

    /// An open connection. `identity` is `nil` while the server is still looking it up.
    struct Client: Identifiable, Equatable {
        let id: UUID
        let connectedAt: Date
        var identity: MCPClientIdentity?
        var declaredName: String?
        var hasSentMessage = false
        var isRecorded = false
    }

    nonisolated static let notificationIdentifierPrefix = "owawidget-mcp-client."
    /// Client names are the client's own words; long ones are cut before they reach the UI.
    static let declaredNameLimit = 80

    @Published private(set) var status: Status = .stopped
    @Published private(set) var clients: [Client] = []
    /// Live connections, for change notifications.
    private var connections: [UUID: MCPConnection] = [:]
    private var pendingPush = PendingPush()

    /// What one connection hears of a push. `mayRead`: the client may read now, as for any tool
    /// call; `mailAllowed`: it may also read mail. `nil`: nothing.
    nonisolated static func delivery(_ pending: PendingPush, mayRead: Bool, mailAllowed: Bool) -> (resources: Bool, toolList: Bool)? {
        let ring = mayRead && (pending.calendar || pending.settings || (pending.mail && mailAllowed))
        guard ring || pending.tools else { return nil }
        return (ring, pending.tools)
    }
    private var pushTask: Task<Void, Never>?
    /// Changes arrive in bursts (a sync, an inbox page): one notification per burst.
    static let pushDelay: Duration = .seconds(2)
    /// Every client that has talked to the server while it was on, newest first. Persisted.
    @Published private(set) var knownClients: [MCPKnownClient] = []
    /// In memory only: who called which tool, never arguments or results.
    @Published private(set) var journal: [JournalEntry] = []
    /// The switches are persisted through `SecureStore` (see ``MCPSettings``), never `UserDefaults`.
    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("enabled=\(isEnabled)")
            if isEnabled {
                // Clients that connected while the switch was off start reading only now.
                for client in clients where client.hasSentMessage && !client.isRecorded {
                    recordKnownClient(client.id)
                }
            }
        }
    }
    @Published var askNewClients: Bool {
        didSet {
            guard askNewClients != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("askNewClients=\(askNewClients)")
        }
    }
    @Published var canCreateMeetings: Bool {
        didSet {
            guard canCreateMeetings != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("createMeetings=\(canCreateMeetings)")
        }
    }
    @Published var canCancelMeetings: Bool {
        didSet {
            guard canCancelMeetings != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("cancelMeetings=\(canCancelMeetings)")
        }
    }
    /// Answering invitations (`respond_to_meeting`), each answer confirmed in a panel.
    @Published var canRespondMeetings: Bool {
        didSet {
            guard canRespondMeetings != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("respondMeetings=\(canRespondMeetings)")
        }
    }
    /// Mail tools in `tools/list` at all; each client is still asked separately.
    @Published var canReadMail: Bool {
        didSet {
            guard canReadMail != oldValue else { return }
            if !canReadMail {
                canSendMail = false
                canAttachFiles = false
                canOrganizeMail = false
                canArrangeMail = false
                // Not `canDownloadAttachments`: it also serves meetings, and an email's files are
                // closed by this switch anyway.
            }
            settingsChanged()
            MCPDebugLog.log("mailRead=\(canReadMail)")
        }
    }
    @Published var canSendMail: Bool {
        didSet {
            guard canSendMail != oldValue else { return }
            if !canSendMail { canAttachFiles = false }
            settingsChanged()
            MCPDebugLog.log("mailSend=\(canSendMail)")
        }
    }
    /// Files from the Mac in `prepare_mail`; needs `canSendMail`.
    @Published var canAttachFiles: Bool {
        didSet {
            guard canAttachFiles != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("mailAttachFiles=\(canAttachFiles)")
        }
    }
    /// Marking threads read or unread (`set_mail_read`); needs `canReadMail`.
    @Published var canOrganizeMail: Bool {
        didSet {
            guard canOrganizeMail != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("mailOrganize=\(canOrganizeMail)")
        }
    }
    /// Moving and flagging conversations (`move_mail`, `set_mail_flag`); needs `canReadMail`.
    @Published var canArrangeMail: Bool {
        didSet {
            guard canArrangeMail != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("mailArrange=\(canArrangeMail)")
        }
    }
    /// Attachment files of emails and meetings, and pictures pasted into emails
    /// (`get_mail_attachment`). A meeting's need no `canReadMail`.
    @Published var canDownloadAttachments: Bool {
        didSet {
            guard canDownloadAttachments != oldValue else { return }
            settingsChanged()
            MCPDebugLog.log("mailAttachments=\(canDownloadAttachments)")
        }
    }
    /// What the tool calls read. The gate (`authorize`) and the tools must see the same switches:
    /// when the tools re-read a store of their own, flipping that store from outside opened the
    /// tools while the gate still thought the server was off and let every call through.
    private let settingsSnapshot: MCPSettingsSnapshot

    private(set) var socketPath: String = ""
    private var listener: MCPSocketListener?
    private var watchdog: Timer?
    private var toolbox: MCPToolbox?

    /// The full Exchange id behind a short mail id the MCP tools handed out (`owawidget://`
    /// links carry either). The handles live in memory: after a restart a short id is unknown.
    func resolveMailID(_ id: String) -> String? {
        toolbox?.mailTools?.resolve(id)
    }
    private var handler: MCPProtocolHandler?
    private var verifier: MCPPeerVerifier?
    private let inspector = MCPSystemProcessInspector()
    private var approval: MCPClientApprovalController?
    /// The second question, about mail, for clients already allowed to read the calendar.
    private var mailApproval: MCPClientApprovalController?
    private var mailUnansweredUntil: [String: Date] = [:]
    private var unansweredUntil: [String: Date] = [:]

    private init() {
        let settings = MCPSettingsStore.load()
        isEnabled = settings.serverEnabled
        askNewClients = settings.askNewClients
        canCreateMeetings = settings.createMeetings
        canCancelMeetings = settings.cancelMeetings
        canRespondMeetings = settings.respondMeetings
        canReadMail = settings.mailRead
        canSendMail = settings.mailRead && settings.mailSend
        canOrganizeMail = settings.mailRead && settings.mailOrganize
        canArrangeMail = settings.mailRead && settings.mailArrange
        canDownloadAttachments = settings.mailAttachments
        canAttachFiles = settings.isOn(.attachFiles)
        settingsSnapshot = MCPSettingsSnapshot(settings)
    }

    private func settingsChanged() {
        let settings = MCPSettings(
            serverEnabled: isEnabled,
            createMeetings: canCreateMeetings,
            askNewClients: askNewClients,
            mailRead: canReadMail,
            mailSend: canReadMail && canSendMail,
            mailOrganize: canReadMail && canOrganizeMail,
            mailArrange: canReadMail && canArrangeMail,
            mailAttachments: canDownloadAttachments,
            mailAttachFiles: canReadMail && canSendMail && canAttachFiles,
            cancelMeetings: canCancelMeetings,
            respondMeetings: canRespondMeetings
        )
        let old = settingsSnapshot.current
        if !isEnabled { toolbox?.changeTools?.invalidate() }
        else if !canReadMail { toolbox?.changeTools?.invalidate(mailOnly: true) }
        settingsSnapshot.update(settings)
        _ = MCPSettingsStore.shared.save(settings)
        // A client learns of the change without reconnecting: the change resource rings for a
        // switch in `settings`, `tools/list_changed` for a mail tool that came or went.
        let push = settings.push(since: old)
        if !push.isEmpty {
            schedulePush(PendingPush(settings: push.switches, tools: push.toolList))
        }
    }

    /// Starts listening. Called from the menu-bar label's `onAppear`, which runs at launch;
    /// later calls are no-ops.
    func start(calendarService: CalendarService, mailService: MailService? = nil) {
        guard toolbox == nil else { return }
        MCPDebugLog.reset()

        // One budget for every MCP request to Exchange, calendar and mail alike.
        let accessGuard = MCPAccessGuard(calendarService: calendarService)
        let calendarTools = MCPCalendarTools(
            calendarService: calendarService,
            accessGuard: accessGuard,
            isEnabled: { [settingsSnapshot] in settingsSnapshot.current.serverEnabled },
            settings: { [settingsSnapshot] in settingsSnapshot.current }
        )
        let mailTools = MCPMailTools(
            calendarService: calendarService,
            accessGuard: accessGuard,
            handOff: { [weak mailService] request in mailService?.compose(request) },
            canHandOff: { [weak mailService] in mailService?.settings.enabled ?? false },
            isEnabled: { [settingsSnapshot] in settingsSnapshot.current.serverEnabled && settingsSnapshot.current.isOn(.readMail) },
            canSend: { [settingsSnapshot] in settingsSnapshot.current.isOn(.prepareMail) },
            canOrganize: { [settingsSnapshot] in settingsSnapshot.current.isOn(.markMail) },
            canArrange: { [settingsSnapshot] in settingsSnapshot.current.isOn(.arrangeMail) },
            canDownloadAttachments: { [settingsSnapshot] in settingsSnapshot.current.serverEnabled && settingsSnapshot.current.isOn(.downloadAttachments) },
            canAttachFiles: { [settingsSnapshot] in settingsSnapshot.current.serverEnabled && settingsSnapshot.current.isOn(.attachFiles) },
            readMarker: mailService,
            arrangeObserver: mailService,
            meetingCalendar: calendarTools
        )
        calendarTools.meetingMail = mailTools
        calendarTools.attachmentNaming = mailTools
        let pollInterval: () -> TimeInterval = { [weak mailService] in
            TimeInterval((mailService?.settings.pollMinutes ?? 2) * 60)
        }
        let inboxWatcher = MCPInboxWatcher(
            calendarService: calendarService,
            accessGuard: accessGuard,
            feed: calendarService.changeFeed,
            interval: pollInterval
        )
        mailService?.inboxCountsObserver = { [weak inboxWatcher] accountID, unread, total in
            inboxWatcher?.countsObserved(accountID: accountID, unread: unread, total: total)
        }
        let changeTools = MCPChangeTools(
            calendarService: calendarService,
            calendarTools: calendarTools,
            mailTools: mailTools,
            watcher: inboxWatcher,
            isEnabled: { [settingsSnapshot] in settingsSnapshot.current.serverEnabled },
            checkInterval: pollInterval
        )
        calendarService.changeFeed.onAppend = { calendar, mail in
            MCPServerService.shared.changesRecorded(calendar: calendar, mail: mail)
        }
        let toolbox = MCPToolbox(calendarTools: calendarTools, mailTools: mailTools, changeTools: changeTools, settings: settingsSnapshot) { tool, client, isError in
            MCPServerService.shared.record(tool: tool, client: client, isError: isError)
        }
        self.toolbox = toolbox
        let info = Bundle.main.infoDictionary
        handler = MCPProtocolHandler(
            serverName: "owa-widget",
            serverTitle: "OWA Widget",
            serverVersion: (info?["CFBundleShortVersionString"] as? String) ?? "dev",
            instructions: MCPToolRegistry.instructions,
            toolsProvider: { toolbox.tools }
        )

        verifier = MCPPeerVerifier.forCurrentApp(bridgePath: bridgePath)
        let approval = MCPClientApprovalController()
        approval.onDecision = { key, allowed in
            MCPServerService.shared.setAccess(allowed ? .allowed : .denied, forKey: key)
        }
        approval.onTimeout = { key in
            MCPServerService.shared.unansweredUntil[key] = Date().addingTimeInterval(MCPServerService.unansweredQuestionCooldown)
        }
        self.approval = approval
        let mailApproval = MCPClientApprovalController()
        mailApproval.onDecision = { key, allowed in
            MCPServerService.shared.setMailAccess(allowed ? .allowed : .denied, forKey: key)
        }
        mailApproval.onTimeout = { key in
            MCPServerService.shared.mailUnansweredUntil[key] = Date().addingTimeInterval(MCPServerService.unansweredQuestionCooldown)
        }
        self.mailApproval = mailApproval
        knownClients = MCPKnownClientList.sorted(MCPKnownClientsStore.shared.load() ?? [])

        let bundleID = Bundle.main.bundleIdentifier ?? "com.owawidget.MacOwaWidget"
        socketPath = MCPSocketPath.socketURL(
            bundleIdentifier: bundleID,
            homeDirectory: MCPSocketPath.userHomeDirectory()
        ).path
        startListener()

        // Cache cleaners or a second copy of the app can delete or replace the socket file;
        // without this the server would go silently unreachable until the next launch.
        watchdog = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in MCPServerService.shared.checkSocket() }
        }
    }

    /// Path of the bridge binary inside this bundle, for the configuration snippets.
    var bridgePath: String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/owawidget-mcp", isDirectory: false)
            .path
    }

    var isBridgeInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: bridgePath)
    }

    // MARK: - Listener

    private func startListener() {
        guard let toolbox, let handler else { return }
        guard MCPSocketPath.fitsSocketAddress(URL(fileURLWithPath: socketPath)) else {
            status = .unavailable("Socket path is too long: \(socketPath)")
            MCPDebugLog.log("socket path too long: \(socketPath.utf8.count) bytes")
            return
        }
        let listener = MCPSocketListener(path: socketPath) { channel in
            Task { @MainActor in
                MCPServerService.shared.accept(channel, toolbox: toolbox, handler: handler)
            }
        }
        do {
            try listener.start()
            self.listener = listener
            status = .listening
            MCPDebugLog.log("listening at \(socketPath)")
        } catch {
            status = .unavailable(error.localizedDescription)
            MCPDebugLog.log("listen failed: \(error.localizedDescription)")
        }
    }

    /// Rebinds a running listener whose socket file vanished or was replaced. A listener that
    /// never started (path too long, another copy serving) stays down: retrying every minute
    /// would only repeat the same failure in the log.
    private func checkSocket() {
        guard let listener, !listener.isSocketFileIntact else { return }
        MCPDebugLog.log("socket file missing or replaced, rebinding")
        listener.stop()
        self.listener = nil
        startListener()
    }

    private func accept(_ channel: MCPSocketChannel, toolbox: MCPToolbox, handler: MCPProtocolHandler) {
        let clientID = UUID()
        clients.append(Client(id: clientID, connectedAt: Date()))
        MCPDebugLog.log("client connected (\(clients.count) active)")
        // Read now: the kernel keeps the peer's credentials, but its pid means something only
        // while the process lives.
        let peer = channel.peerCredentials()
        let verifier = verifier ?? MCPPeerVerifier(requirementText: nil, bridgePath: bridgePath)
        let inspector = inspector
        // Signature checks and process lookups take milliseconds; keep them off the main actor.
        // The client's lines wait in the socket meanwhile.
        Task.detached {
            let identity = Self.identify(peer, verifier: verifier, inspector: inspector)
            await MainActor.run {
                MCPServerService.shared.serve(channel, clientID: clientID, identity: identity, toolbox: toolbox, handler: handler)
            }
        }
    }

    nonisolated static func identify(
        _ peer: MCPPeerCredentials?,
        verifier: MCPPeerVerifier,
        inspector: any MCPProcessInspecting
    ) -> MCPClientIdentity {
        guard let peer else { return .unknown(kind: .direct, pid: 0) }
        let kind = verifier.kind(of: peer, executablePath: MCPSystemProcessInspector.executablePath(peer.pid))
        return MCPClientIdentifier.identify(peerPID: peer.pid, kind: kind, inspector: inspector)
    }

    private func serve(
        _ channel: MCPSocketChannel,
        clientID: UUID,
        identity: MCPClientIdentity,
        toolbox: MCPToolbox,
        handler: MCPProtocolHandler
    ) {
        if let index = clients.firstIndex(where: { $0.id == clientID }) {
            clients[index].identity = identity
        }
        MCPDebugLog.log("client identified: kind=\(identity.kind.rawValue) pid=\(identity.pid) name=\(identity.name) path=\(identity.executablePath) script=\(identity.script ?? "-")")
        let connection = MCPConnection(
            channel: channel,
            handler: handler,
            tools: MCPGatedToolbox(base: toolbox, clientID: clientID),
            clientLabel: identity.isResolved ? identity.name : nil
        ) { event in
            Task { @MainActor in MCPServerService.shared.handle(event, clientID: clientID) }
        }
        connections[clientID] = connection
        Task {
            await connection.run()
            await MainActor.run { MCPServerService.shared.disconnected(clientID) }
        }
    }

    // MARK: - Change notifications

    /// What the next push carries: changes in the feed, switches, the tool list.
    struct PendingPush: Equatable, Sendable {
        var calendar = false
        var mail = false
        var settings = false
        var tools = false

        mutating func merge(_ other: PendingPush) {
            calendar = calendar || other.calendar
            mail = mail || other.mail
            settings = settings || other.settings
            tools = tools || other.tools
        }
    }

    private func changesRecorded(calendar: Bool, mail: Bool) {
        schedulePush(PendingPush(calendar: calendar, mail: mail))
    }

    private func schedulePush(_ push: PendingPush) {
        pendingPush.merge(push)
        guard pushTask == nil else { return }
        pushTask = Task { @MainActor in
            try? await Task.sleep(for: Self.pushDelay)
            MCPServerService.shared.pushChanges()
        }
    }

    /// Mail changes ring only for clients allowed to read mail: for the rest there is nothing new
    /// in `get_changes`, and the ring alone would say when mail arrived. A switch rings for every
    /// client that may read: `settings` is in its `get_status` as well.
    ///
    /// `tools/list_changed` goes to every connection, like `tools/list` itself answers anyone.
    private func pushChanges() {
        let pending = pendingPush
        pendingPush = PendingPush()
        pushTask = nil
        for (clientID, connection) in connections {
            // Access taken away after subscribing: the subscription stays, the ringing stops.
            guard let delivery = Self.delivery(
                pending,
                mayRead: mayReadQuietly(clientID),
                mailAllowed: changesMailAccess(clientID) == .allowed
            ) else { continue }
            Task { await connection.notify(resources: delivery.resources, toolList: delivery.toolList) }
        }
    }

    private func handle(_ event: MCPConnectionEvent, clientID: UUID) {
        guard let index = clients.firstIndex(where: { $0.id == clientID }) else { return }
        switch event {
        case .firstMessage(let declaredName):
            clients[index].hasSentMessage = true
            clients[index].declaredName = declaredName.map { String($0.prefix(Self.declaredNameLimit)) }
            if isEnabled { recordKnownClient(clientID) }
        case .declaredName(let name):
            let name = String(name.prefix(Self.declaredNameLimit))
            clients[index].declaredName = name
            if clients[index].isRecorded, let key = clients[index].identity?.key {
                updateKnownClients(MCPKnownClientList.noteDeclaredName(name, forKey: key, in: knownClients))
            }
        case .bridgeHello(let hello):
            // Only for comparison in the log: the identity above never depends on it.
            let found = clients[index].identity
            MCPDebugLog.log("bridge hello claims parent pid=\(hello.parent_pid) path=\(hello.parent_path ?? "-"); server found kind=\(found?.kind.rawValue ?? "-") pid=\(found?.pid ?? 0)")
        }
    }

    private func recordKnownClient(_ clientID: UUID) {
        guard let index = clients.firstIndex(where: { $0.id == clientID }),
              !clients[index].isRecorded,
              let identity = clients[index].identity, identity.isResolved else { return }
        clients[index].isRecorded = true
        var (list, isNew) = MCPKnownClientList.record(
            identity,
            at: Date(),
            in: knownClients,
            newClientAccess: askNewClients ? .pending : .allowed,
            protecting: approval?.askingKeys ?? []
        )
        if let declared = clients[index].declaredName {
            list = MCPKnownClientList.noteDeclaredName(declared, forKey: identity.key, in: list)
        }
        updateKnownClients(list)
        if isNew {
            MCPDebugLog.log("new client: \(identity.key)")
        }
        let access = knownClients.first { $0.key == identity.key }?.access
        switch MCPClientAccessPolicy.verdict(for: access, askNewClients: askNewClients) {
        case .ask:
            // Up at once, so the answer is usually in before the client's first tool call.
            if let request = approvalRequest(clientID), !isCoolingDown(identity.key) {
                approval?.ask(request)
            }
        case .allow:
            // The question is off: the notification is all the user gets.
            if isNew { Self.notifyNewClient(identity) }
        case .deny:
            break
        }
    }

    // MARK: - Access

    /// The gate's refusals, each with its code. Mail switched off is `MCPToolError.settingOff`
    /// (`mail_not_allowed` with the setting named), made where the app's language is known.
    @MainActor
    enum Refusal {
        static let serverDisabled = MCPToolError(.serverDisabled, MCPCalendarTools.disabledMessage)
        static let unidentified = MCPToolError(.clientNotApproved, MCPServerService.unidentifiedMessage)
        static let denied = MCPToolError(.clientNotApproved, MCPServerService.deniedMessage)
        static let waiting = MCPToolError(.approvalPending, MCPServerService.waitingMessage)
        static let mailDenied = MCPToolError(.mailNotAllowed, MCPServerService.mailDeniedMessage)
        static let mailWaiting = MCPToolError(.approvalPending, MCPServerService.mailWaitingMessage)
    }

    /// `nil` when the client may call tools; otherwise the refusal it gets instead.
    func authorize(_ clientID: UUID) async -> MCPToolError? {
        // Fails closed: a disabled server refuses here too, not only inside the tools, so no
        // single switch can open the tools behind the gate's back.
        guard isEnabled else { return Refusal.serverDisabled }
        // Gone already: no reply can reach it, and a call nobody can attribute is not allowed.
        guard let index = clients.firstIndex(where: { $0.id == clientID }) else { return Refusal.unidentified }
        guard let identity = clients[index].identity, identity.isResolved else {
            return askNewClients ? Refusal.unidentified : nil
        }
        if !clients[index].isRecorded { recordKnownClient(clientID) }
        let access = knownClients.first { $0.key == identity.key }?.access
        switch MCPClientAccessPolicy.verdict(for: access, askNewClients: askNewClients) {
        case .allow:
            return nil
        case .deny:
            return Refusal.denied
        case .ask:
            guard !isCoolingDown(identity.key), let approval, let request = approvalRequest(clientID) else {
                return Refusal.waiting
            }
            switch await approval.decision(for: request) {
            case .allowed: return nil
            case .denied: return Refusal.denied
            case .timedOut, .cancelled: return Refusal.waiting
            }
        }
    }

    /// `nil` when the client may use the mail tools; otherwise the refusal it gets instead.
    /// Asked after `authorize` let the call through: mail is a separate decision for every
    /// client, whatever the "ask new clients" setting says.
    func authorizeMail(_ clientID: UUID, tool: String) async -> MCPToolError? {
        guard canReadMail else { return MCPToolError.settingOff(.readMail, MCPMailTools.disabledMessage, code: .mailNotAllowed) }
        guard let client = clients.first(where: { $0.id == clientID }),
              let identity = client.identity, identity.isResolved else { return Refusal.unidentified }
        switch knownClients.first(where: { $0.key == identity.key })?.mailAccess {
        case .allowed?:
            return nil
        case .denied?:
            return Refusal.mailDenied
        case .pending?, nil:
            if let until = mailUnansweredUntil[identity.key], until > Date() { return Refusal.mailWaiting }
            guard let mailApproval, var request = approvalRequest(clientID) else { return Refusal.mailWaiting }
            request.forMail = true
            request.canSendMail = canSendMail
            request.canOrganizeMail = canOrganizeMail
            request.canArrangeMail = canArrangeMail
            updateKnownClients(MCPKnownClientList.setMailAccess(.pending, forKey: identity.key, in: knownClients))
            switch await mailApproval.decision(for: request) {
            case .allowed: return nil
            case .denied: return Refusal.mailDenied
            case .timedOut, .cancelled: return Refusal.mailWaiting
            }
        }
    }

    /// `authorize` without the question: whether this client may read right now.
    private func mayReadQuietly(_ clientID: UUID) -> Bool {
        guard isEnabled, let identity = clients.first(where: { $0.id == clientID })?.identity else { return false }
        guard identity.isResolved else { return !askNewClients }
        let access = knownClients.first { $0.key == identity.key }?.access
        return MCPClientAccessPolicy.verdict(for: access, askNewClients: askNewClients) == .allow
    }

    func listen(_ tools: MCPChangeTools, clientID: UUID, name: String, arguments: [String: JSONValue]) async -> MCPToolResult {
        guard let identity = clients.first(where: { $0.id == clientID })?.identity, identity.isResolved else {
            return .failure(.clientNotApproved, "A recognized client is required")
        }
        return await tools.subscription(name, arguments, owner: identity.key) {
            guard self.isEnabled, self.clients.contains(where: { $0.id == clientID && $0.identity?.key == identity.key }) else { return nil }
            let access = self.knownClients.first { $0.key == identity.key }?.access
            guard case .allow = MCPClientAccessPolicy.verdict(for: access, askNewClients: self.askNewClients) else { return nil }
            return self.changesMailAccess(clientID)
        }
    }

    /// Whether `get_changes` may give this client mail. Never asks: a question popping up from a
    /// background refresh would be a surprise; the mail tools ask.
    func changesMailAccess(_ clientID: UUID) -> MCPChangeTools.MailAccess {
        guard canReadMail else { return .off }
        guard let identity = clients.first(where: { $0.id == clientID })?.identity, identity.isResolved,
              knownClients.first(where: { $0.key == identity.key })?.mailAccess == .allowed else { return .notAllowed }
        return .allowed
    }

    func setMailAccess(_ access: MCPClientAccess?, forKey key: String) {
        MCPDebugLog.log("set mail access \(access?.rawValue ?? "none"): \(key)")
        if access != .allowed { toolbox?.changeTools?.invalidate(owner: key, mailOnly: true) }
        updateKnownClients(MCPKnownClientList.setMailAccess(access, forKey: key, in: knownClients))
        mailUnansweredUntil[key] = nil
        if let access, access != .pending {
            mailApproval?.resolve(key: key, allowed: access == .allowed)
        }
    }

    static let mailDeniedMessage = "The user has not allowed this client to read their mail, so nothing was read. "
        + "They can change that in OWA Widget → Settings → AI (MCP) → Clients."
    static let mailWaitingMessage = "OWA Widget is asking the user whether this client may read their mail and has no answer yet, "
        + "so nothing was read. Ask the user to answer the question in OWA Widget, then retry."

    /// Allow or deny from the client list; answers an open question about that client too.
    func setAccess(_ access: MCPClientAccess, forKey key: String) {
        MCPDebugLog.log("set access \(access.rawValue): \(key)")
        if access != .allowed { toolbox?.changeTools?.invalidate(owner: key) }
        updateKnownClients(MCPKnownClientList.setAccess(access, forKey: key, in: knownClients))
        unansweredUntil[key] = nil
        if access != .pending {
            approval?.resolve(key: key, allowed: access == .allowed)
        }
    }

    private func isCoolingDown(_ key: String) -> Bool {
        guard let until = unansweredUntil[key] else { return false }
        if until > Date() { return true }
        unansweredUntil[key] = nil
        return false
    }

    private func approvalRequest(_ clientID: UUID) -> MCPClientApprovalRequest? {
        guard let client = clients.first(where: { $0.id == clientID }),
              let identity = client.identity, identity.isResolved else { return nil }
        return MCPClientApprovalRequest(
            key: identity.key,
            name: identity.name,
            executablePath: identity.executablePath,
            script: identity.script,
            kind: identity.kind,
            declaredName: client.declaredName,
            canCreateMeetings: canCreateMeetings,
            canCancelMeetings: canCancelMeetings,
            canRespondMeetings: canRespondMeetings,
            canDownloadAttachments: canDownloadAttachments
        )
    }

    static let deniedMessage = "The user has not allowed this client to use OWA Widget, so nothing was read. "
        + "They can change that in OWA Widget → Settings → AI (MCP) → Clients."
    static let waitingMessage = "OWA Widget is asking the user whether to allow this client and has no answer yet, "
        + "so nothing was read. Ask the user to answer the question in OWA Widget, or to allow the client in "
        + "Settings → AI (MCP) → Clients, then retry."
    static let unidentifiedMessage = "OWA Widget could not tell which program this connection belongs to, "
        + "so it cannot ask the user about it and nothing was read."

    private func updateKnownClients(_ list: [MCPKnownClient]) {
        guard list != knownClients else { return }
        knownClients = list
        _ = MCPKnownClientsStore.shared.save(list)
    }

    /// Removes a client from the list; its next connection notifies again.
    func forgetKnownClient(_ key: String) {
        toolbox?.changeTools?.invalidate(owner: key)
        MCPDebugLog.log("forget client: \(key)")
        updateKnownClients(knownClients.filter { $0.key != key })
        mailUnansweredUntil[key] = nil
        for index in clients.indices where clients[index].identity?.key == key {
            clients[index].isRecorded = false
        }
    }

    func isConnected(_ key: String) -> Bool {
        clients.contains { $0.identity?.key == key }
    }

    private static func notifyNewClient(_ identity: MCPClientIdentity) {
        let localization = LocalizationService()
        let content = UNMutableNotificationContent()
        content.title = localization.tr("mcp.clients.notification.title")
        let path = [identity.executablePath, identity.script].compactMap { $0 }.joined(separator: " ")
        content.body = localization.tr("mcp.clients.notification.body", identity.name, path)
        let request = UNNotificationRequest(
            identifier: notificationIdentifierPrefix + MCPShortHash.hex(identity.key, bytes: 8),
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func disconnected(_ id: UUID) {
        clients.removeAll { $0.id == id }
        connections[id] = nil
        MCPDebugLog.log("client disconnected (\(clients.count) active)")
    }

    private func record(tool: String, client: String?, isError: Bool) {
        MCPDebugLog.log("call \(tool) client=\(client ?? "-") error=\(isError)")
        journal.insert(JournalEntry(date: Date(), tool: tool, client: client, isError: isError), at: 0)
        if journal.count > Self.journalLimit {
            journal.removeLast(journal.count - Self.journalLimit)
        }
    }
}

/// The toolbox one connection sees: every tool call first asks `MCPServerService.authorize`
/// whether this client may read. `tools/list` and the handshake are not gated — they carry no
/// calendar data, and a client that fails to start because a question is open is worse.
struct MCPGatedToolbox: MCPToolProviding {
    let base: MCPToolbox
    let clientID: UUID

    var tools: [MCPToolDefinition] { base.tools }

    func authorizeSubscription() async -> String? {
        await MCPServerService.shared.authorize(clientID)?.message
    }

    func callTool(name: String, arguments: [String: JSONValue], client: String?) async -> MCPToolResult {
        if let refusal = await MCPServerService.shared.authorize(clientID) {
            await base.recordCall(name, client, true)
            return .failure(refusal)
        }
        // Reading the mailbox has its own consent. Without mail tools a mail call fails on its own.
        if await base.mailTools?.readsMail(tool: name, arguments: arguments) == true, let refusal = await MCPServerService.shared.authorizeMail(clientID, tool: name) {
            await base.recordCall(name, client, true)
            return .failure(refusal)
        }
        if MCPChangeTools.handles(name, arguments), let tools = base.changeTools {
            let result = await MCPServerService.shared.listen(tools, clientID: clientID, name: name, arguments: arguments)
            await base.recordCall(name, client, result.isError)
            return result
        }
        if name == MCPChangeTools.toolName {
            let access = await MCPServerService.shared.changesMailAccess(clientID)
            return await base.callTool(name: name, arguments: arguments, client: client, mailAccess: access)
        }
        return await base.callTool(name: name, arguments: arguments, client: client)
    }
}
