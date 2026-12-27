import AppKit
import EventKit
import Foundation
import os.log

protocol NotificationServicing: Actor {
    func setup(localization: NotificationLocalization)
    func requestAuthorization() async
    func removeAllPendingMeetingNotifications() async
    func scheduleNotifications(
        for events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization
    ) async
}

@MainActor
protocol CustomMeetingReminderControlling: AnyObject {
    func discardReminders(for accountID: UUID)
    func cancelAll(closeActiveReminder: Bool)
    func reschedule(
        events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization,
        sound: MeetingReminderSound
    )
}

@MainActor
final class CalendarService: ObservableObject {
    @Published private(set) var events: [CalendarEvent] = []
    /// Period `events` was last fetched for and when. `nil` until a sync or the disk cache
    /// provides one. Read by the MCP server: `events` may come from a days-old cache or survive a
    /// failed sync, and a model answering from them has to know how fresh they are.
    @Published private(set) var eventCoverage: EventCoverage?
    // Coverage describes a date range, even for a partial cache. Only a successful
    // full sync verifies the configured accounts. Keep that proof across a normal
    // refresh, but never let entering .syncing erase a previous failure.
    private var confirmedAccounts: Set<CalendarAccount>?
    @Published private(set) var syncStatus: SyncStatus = .idle {
        didSet {
            if syncStatus.isError || syncStatus.isOfflineCached || syncStatus.blocksSync {
                confirmedAccounts = nil
            }
        }
    }
    /// The last sync failed for want of a connection (no VPN, no network) rather than with an
    /// answer from the server; a full successful sync clears it. Mail makes no background
    /// requests meanwhile: each would only wait out the same timeout.
    @Published private(set) var lastSyncFailedOnConnection = false
    @Published private(set) var accounts: [CalendarAccount] = []
    /// Bumped whenever the providers are rebuilt (credentials changed, account added): the mail
    /// service drops what it read through the old ones.
    @Published private(set) var providerGeneration = 0 {
        didSet { confirmedAccounts = nil }
    }

    /// `true` when the account store holds something this build could not read — most often a
    /// Keychain the user has not authorised yet after an update changed the app's code signature.
    ///
    /// Kept apart from "no accounts" because the two need opposite UI: the first-run empty state
    /// tells the user to add an account, and doing that writes a fresh list over the container
    /// that is still on disk. See ``SecureCodableStore/LoadOutcome``.
    @Published private(set) var accountStoreUnreadable = false
    /// Exchange accounts left out of sync for want of a usable password: none saved, or one saved
    /// for another server or login (see ``storedPassword(for:)``). The popover asks for it.
    @Published private(set) var accountsNeedingPassword: [CalendarAccount] = []

    /// A meeting the popover should show as soon as it is on screen — set by "Open" on the
    /// invitation panel, consumed (and cleared) by `PopoverView`.
    @Published private(set) var eventFocusRequest: EventFocusRequest?

    /// New invitations still waiting for an answer — what the badge and the popover list show.
    @Published private(set) var unhandledInvitationIDs: Set<String> = []

    /// Selected popover size preset. Published so the popover frame and the footer
    /// quick-switcher update live; persisted on every change. Storing the preset (not a
    /// raw size) guarantees the popover is always one of the offered sizes.
    @Published var popoverSizePreset: PopoverSize.Preset = PopoverSizePresetStore.load() {
        didSet { PopoverSizePresetStore.save(popoverSizePreset) }
    }

    /// Pixel size for the popover frame, derived from the selected preset.
    var popoverSize: PopoverSize { popoverSizePreset.size }

    private var providers: [any CalendarProvider] = []
    /// Live only while an EventKit account exists. Removed when the last one goes away, and never
    /// torn down in `deinit`: the service is owned by the app and outlives every other object.
    private var eventStoreChangeObserver: NSObjectProtocol?
    private var eventStoreChangeDebounce: Task<Void, Never>?
    private let scheduler = SyncScheduler()
    private let notificationService: any NotificationServicing
    private let eventKitStore: any EventKitStoring
    private let customMeetingReminders: any CustomMeetingReminderControlling
    private let usesPersistedAccounts: Bool
    private let eventCacheStore: any EventCacheStoring
    private let invitationTracker: any MeetingInvitationTracking
    /// Internal rather than private so tests can check the default panel gets its handlers.
    let invitationAlerts: any MeetingInvitationAlertPresenting
    private var invitationLocalization: MeetingInvitationLocalization = .english
    private let log = Logger(subsystem: "com.owawidget", category: "CalendarService")
    private var notificationLocalization: NotificationLocalization
    private var nextSyncID = 0
    private var activeSyncIDs = Set<Int>()
    private var syncRequestGate = SyncRequestGate()

    /// An answer the app gave that no sync speaks for yet. A sync already on its way when the
    /// answer was sent — or started before Exchange confirmed it — can bring the meeting back as
    /// it was, and writing that over `events` would show the old answer until the next sync.
    private struct UnsettledAnswer {
        let token: Int
        let accountID: UUID
        let type: MeetingResponseType
        /// `nextSyncID` when Exchange confirmed the answer: a sync with a higher ID started after
        /// that and has the final word. `nil` while the request is on its way.
        var confirmedAtSyncID: Int?
    }

    /// Keyed by event ID.
    private var unsettledAnswers: [String: UnsettledAnswer] = [:]
    private var nextAnswerToken = 0

    // MARK: - Auth circuit breaker

    /// Number of consecutive sync cycles that failed with an auth error (401/440).
    /// A single transient blip (session expiry, load-balancer hiccup, an AD lockout
    /// triggered by another stale device) should not latch the "wrong password" state,
    /// so we only suspend sync after `authFailureThreshold` failures in a row.
    private var consecutiveAuthFailures = 0

    /// Timestamp of the last auth-block probe (or of the moment we latched). While the
    /// breaker is tripped we let one probe sync through every `authProbeInterval` so a
    /// transient cause — or an AD lockout that has since cleared — self-heals without the
    /// user re-entering the password, and without hammering the server into a new lockout.
    private var lastAuthProbeAt: Date?

    /// Consecutive auth failures required before suspending sync. `2` rides out a single
    /// transient blip while latching on the next failure. Each failed cycle already costs
    /// ~2 credential submissions (the request plus one internal re-auth), so this is the
    /// dominant contributor to AD-lockout risk before the breaker engages — do not raise it
    /// carelessly. (`1` would match the pre-breaker attempt count exactly, at the cost of
    /// surfacing the message on every blip; recovery is handled by the auto-probe either way.)
    private let authFailureThreshold = 2

    /// Minimum spacing between auth-block probes. At one attempt per 30 min the app's own
    /// contribution stays far below any realistic AD lockout threshold/observation window.
    /// In DEBUG it can be shortened via the `OWA_AUTH_PROBE_INTERVAL_SECONDS` default so the
    /// auto-probe is observable live without waiting half an hour.
    #if DEBUG
    private var authProbeInterval: TimeInterval {
        let override = UserDefaults.standard.double(forKey: "OWA_AUTH_PROBE_INTERVAL_SECONDS")
        return override > 0 ? override : 30 * 60
    }
    #else
    private let authProbeInterval: TimeInterval = 30 * 60
    #endif

    /// Source of "now" for the auth breaker's time math. Injectable so probe timing is
    /// deterministically testable; defaults to the system clock in production.
    private let clock: () -> Date

    /// Encrypted account list. Server hostnames and mailbox addresses used to sit in the
    /// preferences plist in cleartext; the password has always lived in ``KeychainService`` and
    /// stays there — moving it here would have made it unrecoverable if either the container or
    /// the master key were lost, and it would not survive Migration Assistant.
    private let accountStore: SecureCodableStore<[CalendarAccount]>
    /// Removes an account's saved password. Injectable: tests must not touch the real Keychain.
    private let forgetPassword: @Sendable (UUID) -> Void
    private var legacyPasswordsForgotten = false
    /// The password a provider is built with, nil when none usable is saved. Injectable for the
    /// same reason as ``forgetPassword``.
    private let passwordFor: @MainActor (CalendarAccount) -> String?

    static let keychainPassword: @MainActor (CalendarAccount) -> String? = { account in
        guard !SecureStore.isRunningTests else { return nil }
        return CalendarService.storedPassword(for: account)
    }

    static let forgetKeychainPassword: @Sendable (UUID) -> Void = { id in
        guard !SecureStore.isRunningTests else { return }
        try? KeychainService.delete(accountID: id)
    }

    static func makeAccountStore(
        secureStore: SecureStore = .shared,
        defaults: UserDefaults = .standard
    ) -> SecureCodableStore<[CalendarAccount]> {
        SecureCodableStore(
            name: "accounts",
            legacyKey: "calendarAccounts",
            store: secureStore,
            defaults: defaults,
            // Accounts cannot be rebuilt from the network: keep the legacy copy until the
            // encrypted one is proven readable.
            policy: .fallBackToLegacy
        )
    }

    /// What changed between syncs, for the MCP `get_changes` tool. Memory only.
    let changeFeed = MCPChangeFeed()
    /// Each account's meetings and window as its last sync fetched them — not `events`, which
    /// also carries what the app changed itself in between (an optimistic RSVP, loaded details),
    /// and would hide those changes from the comparison.
    private var lastFetched: [UUID: (events: [CalendarEvent], window: DateInterval)] = [:]

    private let syncIntervalKey = "syncInterval"
    private let notificationLeadKey = "notificationLeadMinutes"
    private let meetingReminderStyleKey = "meetingReminderStyle"
    private let meetingReminderSoundKey = "meetingReminderSound"
    private let notificationScreenPolicyKey = NotificationScreenPolicy.defaultsKey
    private let notificationPositionKey = NotificationPosition.defaultsKey
    private let menuBarDisplayModeKey = "menuBarDisplayMode"
    private let dimPastMeetingsOnTimelineKey = "dimPastMeetingsOnTimeline"
    private let globalJoinHotkeyEnabledKey = "globalJoinHotkeyEnabled"
    private let invitationAlertsEnabledKey = "invitationAlertsEnabled"
    private let invitationMenuBarBadgeEnabledKey = "invitationMenuBarBadgeEnabled"
    private let invitationPopoverSectionEnabledKey = "invitationPopoverSectionEnabled"
    private let invitationNotifyOrganizerKey = "invitationNotifyOrganizerByDefault"
    private let colleaguesSectionEnabledKey = "colleaguesSectionEnabled"
    private let colleaguesRefreshOnPopoverOpenKey = "colleaguesRefreshOnPopoverOpen"
    private let colleaguesCacheMinutesKey = "colleaguesCacheMinutes"
    private let colleaguesRowLimitKey = "colleaguesRowLimit"
    private let displayTimeZoneKey = AppTimeZone.storageKey

    var syncInterval: TimeInterval {
        get { UserDefaults.standard.double(forKey: syncIntervalKey).nonZero ?? 300 }
        set { UserDefaults.standard.set(newValue, forKey: syncIntervalKey) }
    }

    var notificationLeadMinutes: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: notificationLeadKey)
            return v > 0 ? v : 1
        }
        set { UserDefaults.standard.set(newValue, forKey: notificationLeadKey) }
    }

    var meetingReminderStyle: MeetingReminderStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: meetingReminderStyleKey) else {
                return .inApp
            }
            if let style = MeetingReminderStyle(rawValue: raw) {
                return style
            }
            // Silent migration for legacy values ("system", "both").
            UserDefaults.standard.set(MeetingReminderStyle.inApp.rawValue, forKey: meetingReminderStyleKey)
            return .inApp
        }
        set { UserDefaults.standard.set(MeetingReminderStyle.inApp.rawValue, forKey: meetingReminderStyleKey) }
    }

    var notificationScreenPolicy: NotificationScreenPolicy {
        get { NotificationScreenPolicy.current }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: notificationScreenPolicyKey) }
    }

    var notificationPosition: NotificationPosition {
        get { NotificationPosition.current }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: notificationPositionKey) }
    }

    var meetingReminderSound: MeetingReminderSound {
        get {
            guard let raw = UserDefaults.standard.string(forKey: meetingReminderSoundKey),
                  let sound = MeetingReminderSound(rawValue: raw)
            else { return .default }
            return sound
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: meetingReminderSoundKey) }
    }

    var menuBarDisplayMode: MenuBarDisplayMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: menuBarDisplayModeKey),
                  let mode = MenuBarDisplayMode(rawValue: raw)
            else { return .countdown }
            return mode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: menuBarDisplayModeKey) }
    }

    /// When `true` (default), the popover shows the colleagues section under the meeting list.
    var colleaguesSectionEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: colleaguesSectionEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: colleaguesSectionEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: colleaguesSectionEnabledKey) }
    }

    /// When `true` (default), opening the popover refreshes colleague availability — subject to
    /// the cache below, so a burst of openings still costs one request.
    var colleaguesRefreshOnPopoverOpen: Bool {
        get {
            if UserDefaults.standard.object(forKey: colleaguesRefreshOnPopoverOpenKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: colleaguesRefreshOnPopoverOpenKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: colleaguesRefreshOnPopoverOpenKey) }
    }

    /// How long a downloaded availability grid is reused before another request is worth making.
    /// It bounds requests, not accuracy: the current status is recomputed locally from the grid.
    var colleaguesCacheMinutes: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: colleaguesCacheMinutesKey)
            return stored > 0 ? stored : ColleagueRefreshPolicy.defaultCacheMinutes
        }
        set { UserDefaults.standard.set(newValue, forKey: colleaguesCacheMinutesKey) }
    }

    /// Rows the section shows before "Ещё N". Four keeps the section at ~150 pt of popover height.
    var colleaguesRowLimit: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: colleaguesRowLimitKey)
            return stored > 0 ? stored : 4
        }
        set { UserDefaults.standard.set(newValue, forKey: colleaguesRowLimitKey) }
    }

    /// First account able to answer availability questions about other mailboxes, or `nil`.
    var colleagueAvailabilityAccount: CalendarAccount? {
        accounts.first { $0.accountType.supportsColleagueAvailability }
    }

    /// When `true` (default), ended meetings on today’s timeline render at reduced opacity.
    var dimPastMeetingsOnTimeline: Bool {
        get {
            if UserDefaults.standard.object(forKey: dimPastMeetingsOnTimelineKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: dimPastMeetingsOnTimelineKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: dimPastMeetingsOnTimelineKey) }
    }

    /// When `true` (default), Ctrl+Option+J joins current/next meeting globally.
    var globalJoinHotkeyEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: globalJoinHotkeyEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: globalJoinHotkeyEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: globalJoinHotkeyEnabledKey) }
    }

    /// When `true`, new invitations, moved and cancelled meetings raise the invitation panel, and
    /// the menu bar and popover show what still awaits an answer. Off by default: anyone who
    /// already hears Outlook's new-mail sound would get the same news twice.
    var invitationAlertsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: invitationAlertsEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: invitationAlertsEnabledKey) }
    }

    /// When `true` (default), the menu bar label carries "✉︎N" for new invitations awaiting an
    /// answer. Takes effect only with the popover section on: the section is where the counted
    /// invitations can be seen and hidden. The panel does not depend on either.
    var invitationMenuBarBadgeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: invitationMenuBarBadgeEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: invitationMenuBarBadgeEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: invitationMenuBarBadgeEnabledKey) }
    }

    /// Where "Tell the organizer" starts in the detail card and the invitation panel's bell. On by
    /// default: answering without an email is a deliberate choice, made per answer or here.
    var invitationNotifyOrganizerByDefault: Bool {
        get {
            if UserDefaults.standard.object(forKey: invitationNotifyOrganizerKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: invitationNotifyOrganizerKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: invitationNotifyOrganizerKey) }
    }

    /// Count for the menu bar label; zero while any of the settings is off.
    var menuBarInvitationCount: Int {
        guard invitationMenuBarBadgeEnabled else { return 0 }
        return popoverInvitationGroups.count
    }

    /// When `true`, the popover lists new invitations awaiting an answer above the day timeline,
    /// and the menu bar badge counts them. Off by default: the panel already reports each new
    /// invitation, and without the list a badge left after closing the panel could not be cleared.
    var invitationPopoverSectionEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: invitationPopoverSectionEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: invitationPopoverSectionEnabledKey) }
    }

    /// Invitations for the popover section; empty while either setting is off.
    var popoverInvitationGroups: [MeetingInvitationGroup] {
        guard invitationPopoverSectionEnabled else { return [] }
        return pendingInvitationGroups
    }

    /// New invitations still awaiting an answer, series folded together. Empty while the feature
    /// is off. Deliberately not "everything unanswered": see `MeetingInvitationTrackerState`.
    var pendingInvitationGroups: [MeetingInvitationGroup] {
        guard invitationAlertsEnabled, !unhandledInvitationIDs.isEmpty else { return [] }
        let ids = unhandledInvitationIDs
        return MeetingInvitationPolicy.pendingGroups(in: events.filter { ids.contains($0.id) }, now: Date())
    }

    /// Whether the last sync read every account: only then is a meeting missing from `events`
    /// really absent, and "free" an honest answer.
    var calendarIsComplete: Bool {
        eventCoverage != nil && !accountStoreUnreadable && accountsNeedingPassword.isEmpty
            && confirmedAccounts == Set(accounts)
    }

    /// What else is on at the time of the given meetings (a folded series passes all its
    /// occurrences): the line under an invitation in the panel and the popover.
    func conflictSummary(for eventIDs: [String]) -> MeetingConflictSummary? {
        let occurrences = eventIDs.compactMap { id in events.first { $0.id == id } }
        return MeetingConflictSummary.make(
            occurrences: occurrences,
            events: events,
            coverage: eventCoverage?.interval,
            complete: calendarIsComplete
        )
    }

    /// Takes invitations off the badge without answering them.
    func dismissInvitations(eventIDs: [String]) {
        invitationTracker.dismiss(eventIDs: eventIDs)
        unhandledInvitationIDs = invitationTracker.unhandledEventIDs
    }

    /// Display timezone used for all UI rendering and day boundaries (see `AppTimeZone`).
    /// Defaults to Moscow when unset, preserving the app's original behavior.
    var displayTimeZoneOption: DisplayTimeZoneOption {
        get { DisplayTimeZoneOption(storageValue: UserDefaults.standard.string(forKey: displayTimeZoneKey)) }
        set { UserDefaults.standard.set(newValue.storageValue, forKey: displayTimeZoneKey) }
    }

    init(
        providers: [any CalendarProvider] = [],
        eventCacheStore: any EventCacheStoring = EventCacheStore(),
        accountStore: SecureCodableStore<[CalendarAccount]> = CalendarService.makeAccountStore(),
        notificationService: any NotificationServicing = NotificationService(),
        customMeetingReminders: any CustomMeetingReminderControlling = CustomMeetingReminderController(),
        invitationTracker: any MeetingInvitationTracking = MeetingInvitationTracker(),
        invitationAlerts: (any MeetingInvitationAlertPresenting)? = nil,
        // Injectable so tests can build EventKit-backed accounts without ever constructing an
        // `EKEventStore` — which would put the system calendar prompt one call away from a suite
        // that gates `make release-package`.
        eventKitStore: any EventKitStoring = SystemEventKitStore.shared,
        initialNotificationLocalization: NotificationLocalization = .english,
        loadPersistedAccounts: Bool = true,
        startBackgroundTasks: Bool = true,
        forgetPassword: @escaping @Sendable (UUID) -> Void = CalendarService.forgetKeychainPassword,
        passwordFor: @escaping @MainActor (CalendarAccount) -> String? = CalendarService.keychainPassword,
        clock: @escaping () -> Date = { Date() }
    ) {
        self.forgetPassword = forgetPassword
        self.passwordFor = passwordFor
        self.providers = providers
        self.usesPersistedAccounts = loadPersistedAccounts
        self.eventCacheStore = eventCacheStore
        self.accountStore = accountStore
        self.eventKitStore = eventKitStore
        self.notificationService = notificationService
        self.customMeetingReminders = customMeetingReminders
        self.invitationTracker = invitationTracker
        self.invitationAlerts = invitationAlerts ?? MeetingInvitationAlertController(clock: clock)
        self.clock = clock
        self.notificationLocalization = initialNotificationLocalization
        if let reminderController = customMeetingReminders as? CustomMeetingReminderController {
            reminderController.onJoin = { [weak self] item in
                self?.openJoinURL(for: item)
                PostJoinDismissController.shared.dismissAfterJoin(context: .inAppReminder)
            }
        }
        if let invitationController = self.invitationAlerts as? MeetingInvitationAlertController {
            invitationController.onRespond = { [weak self] eventIDs, action, notify in
                guard let self else { throw CalendarProviderError.notSupported }
                let pending = eventIDs.compactMap { id in self.events.first(where: { $0.id == id }) }
                    .filter { MeetingInvitationPolicy.isAwaitingResponse($0, now: self.clock()) }
                guard !pending.isEmpty else {
                    #if DEBUG
                    DiagnosticLog.event("Invitation respond: event not in calendar")
                    #endif
                    throw CalendarProviderError.notSupported
                }
                return try await self.reply(toInvitation: pending, action: action, notifyOrganizer: notify)
            }
            invitationController.notifyOrganizerByDefault = { [weak self] in
                self?.invitationNotifyOrganizerByDefault ?? true
            }
            invitationController.onOpen = { [weak self] eventID in
                self?.requestEventFocus(eventID)
                MenuBarPopoverOpener.open()
            }
            invitationController.onHide = { [weak self] eventIDs in
                self?.dismissInvitations(eventIDs: eventIDs)
            }
            invitationController.conflictSummary = { [weak self] eventIDs in
                self?.conflictSummary(for: eventIDs)
            }
            invitationController.canDeleteCancelled = { [weak self] eventIDs in
                guard let self else { return false }
                return eventIDs.contains { id in self.events.first { $0.id == id }.map(self.canDeleteCancelled) ?? false }
            }
            invitationController.onDeleteCancelled = { [weak self] eventIDs in
                guard let self else { return CancelledDeletionResult(requested: 0, deleted: 0, removedIDs: [], failure: nil) }
                let targets = eventIDs.compactMap { id in self.events.first { $0.id == id } }
                return await self.deleteCancelled(targets)
            }
        }
        if invitationAlertsEnabled {
            unhandledInvitationIDs = invitationTracker.unhandledEventIDs
        }
        if loadPersistedAccounts {
            loadAccounts()
        }
        loadCachedEvents()

        guard startBackgroundTasks else { return }

        DiagnosticLog.event(
            "CalendarService init accounts=\(accounts.count) cachedEvents=\(events.count)"
        )

        // Drain the cleartext leftovers that nothing else on the startup path would touch.
        Task.detached(priority: .utility) {
            SecureStoreMigrator.runPendingMigrations()
        }

        Task {
            await notificationService.setup(localization: notificationLocalization)
            await rebuildProviders()
            await startScheduler()
        }
    }

    /// First account able to back the create-meeting window, or `nil` when none can.
    ///
    /// Read-only providers (EventKit today) answer `notSupported` to `createMeeting`, so the entry
    /// points ask this before offering the action rather than letting a filled-in form fail on
    /// submit. Picking the first *capable* account also stops an EventKit account that happens to
    /// sort first from hijacking the window.
    var meetingCreationAccount: CalendarAccount? {
        accounts.first { $0.accountType.supportsMeetingCreation }
    }

    var supportsMeetingCreation: Bool { meetingCreationAccount != nil }

    // MARK: - Account management

    /// `password` is `nil` for account types that hold no secret of their own — an EventKit
    /// account is authorised once by the system calendar prompt, not by a credential we store.
    func addAccount(_ account: CalendarAccount, password: String?) throws {
        if let password, account.accountType.requiresPassword {
            try KeychainService.save(password: password, binding: Self.credentialBinding(of: account), accountID: account.id)
        }
        accounts.append(account)

        // Writing to the encrypted store can genuinely fail — the master key lives in the
        // Keychain and the user can decline access. Silently keeping the account in memory would
        // show a working account that vanishes on the next launch, leaving its password behind as
        // an orphaned Keychain item. Roll the whole thing back instead and let the UI report it.
        guard persistAccounts() else {
            accounts.removeLast()
            try? KeychainService.delete(accountID: account.id)
            throw CalendarServiceError.accountPersistenceFailed
        }
        Task { await rebuildProviders() }
    }

    /// Note that a password change is *not* undone if persisting the account then fails: the
    /// caller is told the update failed while the new password stays in the Keychain.
    ///
    /// Left that way deliberately. Rolling it back means reading the old password first, and the
    /// thing that makes the write fail — the Keychain being unavailable — is exactly what would
    /// make that read fail too, so the rollback would silently do nothing in its main case while
    /// looking like a guarantee. The practical impact is small: a password is normally changed
    /// here because it changed on the server, so the Keychain ends up holding the correct one.
    func updateAccount(_ account: CalendarAccount, newPassword: String?) throws {
        guard let idx = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let previous = accounts[idx]
        // The stored password was entered for one server and login. Pointed anywhere else, it
        // would go to whatever host the edit names on the next sync — the credential host check
        // follows the configured server, so it cannot catch this.
        if newPassword == nil, !Self.storedPasswordStillApplies(from: previous, to: account) {
            throw CalendarServiceError.passwordRequiredForNewServer
        }
        if let pwd = newPassword {
            try KeychainService.save(password: pwd, binding: Self.credentialBinding(of: account), accountID: account.id)
        }
        accounts[idx] = account

        guard persistAccounts() else {
            accounts[idx] = previous
            throw CalendarServiceError.accountPersistenceFailed
        }
        // Pointing the account at a different server invalidates every trust decision made for
        // the old one. Done after the write, so a failed persist (which puts `previous` back)
        // does not throw away decisions the account still depends on.
        if Self.serverHost(of: previous) != Self.serverHost(of: account) {
            revokeServerTrust(for: previous)
        }
        // Reusing a settings row must not reuse another mailbox's events or session.
        if previous.accountType.supportsMail && MailboxIdentity(previous) != MailboxIdentity(account) {
            discardCalendarData(for: previous.id)
        }
        Task { await rebuildProviders() }
    }

    /// The server and login a password is saved for, kept inside the Keychain secret with it
    /// (``KeychainPasswordFormat``): the same three things ``storedPasswordStillApplies(from:to:)``
    /// compares. `nil` for an account type with no server of its own.
    static func credentialBinding(of account: CalendarAccount) -> String? {
        guard let host = serverHost(of: account), let port = serverPort(of: account) else { return nil }
        return "\(host):\(port)|\(normalizedLogin(account.email))"
    }

    /// What to do with a password read from the Keychain for `account`.
    enum StoredPasswordUse: Equatable {
        case use(String)
        /// Written before bindings existed: use it, and bind it to this account now.
        case useAndBind(String, binding: String)
        /// Typed for another server or login. The account's settings were changed behind the
        /// app's back (the account store and the old `UserDefaults` key are both writable by any
        /// process of the user), so the password must not go to the server they now name.
        case refuse
    }

    static func use(of stored: StoredPassword, for account: CalendarAccount) -> StoredPasswordUse {
        guard let expected = credentialBinding(of: account) else { return .use(stored.password) }
        guard let binding = stored.binding else { return .useAndBind(stored.password, binding: expected) }
        return binding == expected ? .use(stored.password) : .refuse
    }

    /// The saved password, only if it was saved for the server and login `account` names now.
    ///
    /// An item from before bindings is bound on first read, to the account as it stands: trust on
    /// first use. Whoever could forge the account before this build could take the password then
    /// as well, and from now on the forgery stops working.
    private static let passwordLog = Logger(subsystem: "com.owawidget", category: "CalendarService")

    static func storedPassword(for account: CalendarAccount) -> String? {
        guard let stored = try? KeychainService.load(accountID: account.id) else { return nil }
        switch use(of: stored, for: account) {
        case .use(let password):
            return password
        case .useAndBind(let password, let binding):
            var bound = stored
            bound.binding = binding
            do {
                try KeychainService.bind(bound, accountID: account.id)
            } catch {
                // Still used this time. If the rewrite lost the item, the next launch lists the
                // account as needing a password; otherwise the next read tries again.
                passwordLog.warning("Could not bind the saved password to its server: \(error.localizedDescription, privacy: .private)")
            }
            return password
        case .refuse:
            passwordLog.error("Saved password belongs to another server or login; not used for \(account.displayName, privacy: .private)")
            DiagnosticLog.event("Keychain password binding mismatch id=\(account.id.uuidString.prefix(8))")
            return nil
        }
    }

    /// Whether the password stored for `previous` may stay in place after the edit to `updated`:
    /// only while it still goes to the same server — host and port — under the same login.
    static func storedPasswordStillApplies(from previous: CalendarAccount, to updated: CalendarAccount) -> Bool {
        guard updated.accountType.requiresPassword else { return true }
        guard let host = serverHost(of: updated), host == serverHost(of: previous),
              serverPort(of: updated) == serverPort(of: previous)
        else { return false }
        return normalizedLogin(previous.email) == normalizedLogin(updated.email)
    }

    /// The port an account's server URL names, 443 when it names none (the scheme is always https).
    private static func serverPort(of account: CalendarAccount) -> Int? {
        guard let base = try? OWAClient.parseBaseURL(account.serverURL) else { return nil }
        return base.port ?? 443
    }

    private static func normalizedLogin(_ login: String) -> String {
        login.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Host an account's server URL resolves to, or `nil` for a URL this client cannot parse.
    private static func serverHost(of account: CalendarAccount) -> String? {
        guard account.accountType == .owa,
              let base = try? OWAClient.parseBaseURL(account.serverURL)
        else { return nil }
        return base.host.map { OWACredentialHostPolicy.normalizedHost($0) }
    }

    /// Drops the trust decisions scoped to this account's server: the pinned certificate and any
    /// approved login hosts.
    ///
    /// Both answer the same question — "may this server have your credentials?" — and neither may
    /// outlive the server it was given for. Left behind, they reapply in silence the moment that
    /// host comes back: a pin for a certificate that may have been rotated precisely because it
    /// leaked, or a federation host approved for an account that no longer exists.
    private func revokeServerTrust(for account: CalendarAccount) {
        guard account.accountType == .owa,
              let base = try? OWAClient.parseBaseURL(account.serverURL),
              let host = base.host
        else { return }
        TrustedCertificateStore.untrust(
            forKey: TrustedCertificateStore.key(host: host, port: base.port ?? 443)
        )
        TrustedLoginHostStore.revoke(forKey: TrustedLoginHostStore.key(configuredHost: host))
    }

    func removeAccount(_ account: CalendarAccount) throws {
        try KeychainService.delete(accountID: account.id)
        revokeServerTrust(for: account)
        accounts.removeAll { $0.id == account.id }
        discardCalendarData(for: account.id)
        // No rollback here: the password and the pinned certificate are already gone, so putting
        // the account back would leave it unusable. Surface the failure instead — on the next
        // launch the account reappears from the stale container and has to be removed again.
        guard persistAccounts() else {
            throw CalendarServiceError.accountPersistenceFailed
        }
        Task { await rebuildProviders() }
    }

    /// Drop data synchronously, before the next provider rebuild or any network wait.
    func discardCalendarData(for accountID: UUID) {
        providers.removeAll { $0.account.id == accountID }
        providerGeneration += 1
        // Every in-flight sync now discards its result. A failed account-store
        // write can prevent the follow-up rebuild, so end the spinner here.
        if syncStatus.isSyncing { syncStatus = .idle }
        lastFetched[accountID] = nil
        unsettledAnswers = unsettledAnswers.filter { $0.value.accountID != accountID }
        events.removeAll { $0.accountID == accountID }
        unhandledInvitationIDs.formIntersection(events.map(\.id))
        eventFocusRequest = nil
        if accounts.isEmpty {
            events = []
            eventCoverage = nil
            eventCacheStore.clear()
        } else {
            eventCacheStore.removeEvents(for: accountID)
        }
        invitationAlerts.discardAlerts(for: accountID)
        customMeetingReminders.discardReminders(for: accountID)
        if !events.isEmpty {
            customMeetingReminders.reschedule(events: events, leadMinutes: notificationLeadMinutes,
                                              localization: notificationLocalization, sound: meetingReminderSound)
        }
    }

    // MARK: - Sync

    func syncNow() {
        guard manualSyncAllowed() else { return }
        Task { await performSync(trigger: "manual") }
    }

    /// Applies the request gate and records the attempt. Split out so the awaitable test
    /// counterpart runs the same decision instead of a copy of it.
    private func manualSyncAllowed() -> Bool {
        let now = Date()
        switch syncRequestGate.manualSyncDecision(now: now, hasActiveSync: !activeSyncIDs.isEmpty) {
        case .allow:
            syncRequestGate.recordSyncStarted(at: now)
            log.info("Manual sync requested")
            return true
        case .reject(let reason):
            log.info("Manual sync ignored reason=\(String(describing: reason), privacy: .public)")
            return false
        }
    }

    /// Lifts an authentication block on explicit user request (the footer "retry" action)
    /// and forces an immediate sync, without requiring the user to re-enter the password.
    /// Use when the block was caused by a transient failure or an AD lockout that has since
    /// cleared. Resetting the breaker makes `performSync` bypass the auth guard for this run.
    func retryAfterAuthBlock() {
        guard liftAuthBlockForRetry() else { return }
        Task { await performSync(trigger: "manualAuthRetry") }
    }

    /// Records one auth failure — from a sync cycle or an action request (create/RSVP) — and
    /// decides whether to latch the breaker. Latches (suspending sync until a probe, the
    /// retry action, or a credential update lifts it) when a probe has just failed again, or
    /// once `authFailureThreshold` failures accumulate. Returns `true` when now latched.
    /// Below the threshold the visible status is left to the caller, so a sync keeps showing
    /// cached events and an action surfaces its own error.
    /// `definitive` marks a confirmed credential rejection (we reached the OWA logon surface and
    /// it declined to grant a session). That is not a transient blip, so it latches on the first
    /// failure instead of riding out `authFailureThreshold`. Ambiguous 401/440s on data requests
    /// (session expiry, an LB hiccup, an AD lockout from another device) pass `definitive: false`
    /// and keep the threshold grace.
    @discardableResult
    private func registerAuthFailure(isProbe: Bool, definitive: Bool) -> Bool {
        consecutiveAuthFailures += 1
        guard isProbe || definitive || consecutiveAuthFailures >= authFailureThreshold else {
            return false
        }
        syncStatus = .authenticationRequired
        lastAuthProbeAt = clock()
        return true
    }

    /// Resets the auth circuit breaker so the next `performSync` bypasses the guard.
    /// Returns `false` (and does nothing) when there is no auth block to lift.
    @discardableResult
    private func liftAuthBlockForRetry() -> Bool {
        guard syncStatus.isAuthenticationRequired else { return false }
        consecutiveAuthFailures = 0
        lastAuthProbeAt = nil
        syncStatus = .idle
        log.info("Manual auth-block retry requested")
        return true
    }

    func setInvitationLocalization(_ localization: MeetingInvitationLocalization) {
        invitationLocalization = localization
    }

    /// Asks the popover to show this meeting: the right day, with its detail card open.
    func requestEventFocus(_ eventID: String) {
        eventFocusRequest = EventFocusRequest(eventID: eventID)
    }

    func clearEventFocusRequest() {
        eventFocusRequest = nil
    }

    func setNotificationLocalization(_ localization: NotificationLocalization) {
        guard notificationLocalization != localization else { return }
        notificationLocalization = localization
        Task { await rescheduleMeetingRemindersForCurrentEvents() }
    }

    /// How long invitation alerts must stay off before the tracker forgets what it compared with.
    /// Shortened by tests.
    var invitationTrackerResetDelay: Duration = .seconds(10)
    /// The pending reset; replaced by each change, so only the last switch-off counts.
    private var invitationTrackerResetTask: Task<Void, Never>?

    /// Call after a change in Settings (style, lead time, etc.); Settings apply each change at once.
    func applySavedPreferences() {
        objectWillChange.send()
        invitationTrackerResetTask?.cancel()
        invitationTrackerResetTask = nil
        if !invitationAlertsEnabled {
            invitationAlerts.dismissAll()
            unhandledInvitationIDs = []
            // Forgotten only once the switch has stayed off. Settings apply every change at once,
            // so a switch flipped off and straight back on would otherwise wipe the comparison
            // state, and the next sync would record the calendar silently as a first one —
            // swallowing the invitations that arrived meanwhile. Before, the same flip was undone
            // by not pressing Save.
            // The timer restarts on every change: off, on and off again counts from the last off.
            let delay = invitationTrackerResetDelay
            invitationTrackerResetTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, !self.invitationAlertsEnabled else { return }
                self.invitationTracker.reset()
            }
        }
        Task { await rescheduleMeetingRemindersForCurrentEvents() }
    }

    func performSyncForTests(limitedTo accountTypes: Set<AccountType>? = nil) async {
        await performSync(trigger: "tests", limitedTo: accountTypes)
    }

    /// Awaitable counterpart of `syncNow()` for tests — applies the same request gate and runs the
    /// sync inline. Returns whether the gate let it through.
    @discardableResult
    func syncNowForTests() async -> Bool {
        guard manualSyncAllowed() else { return false }
        await performSync(trigger: "manual")
        return true
    }

    /// Awaitable counterpart of `retryAfterAuthBlock()` for tests — lifts the auth block and
    /// runs the forced sync inline instead of on a detached Task.
    func retryAfterAuthBlockForTests() async {
        guard liftAuthBlockForRetry() else { return }
        await performSync(trigger: "manualAuthRetry")
    }

    func setEventCoverageForTests(_ coverage: EventCoverage?) {
        confirmedAccounts = coverage == nil ? nil : Set(accounts)
        eventCoverage = coverage
    }

    func replaceEventsForTests(_ events: [CalendarEvent]) {
        self.events = events
    }

    func applyResponseTypeForTests(_ type: MeetingResponseType, to eventID: String) {
        applyResponseType(type, to: eventID)
    }

    /// Sets the account list without touching the Keychain or the encrypted store.
    func replaceAccountsForTests(_ accounts: [CalendarAccount]) {
        self.accounts = accounts
    }

    // MARK: - Meeting creation

    private struct FindPeopleTimeoutError: Error {}

    /// The account has no provider yet: nothing could be asked, so nothing is known.
    struct AddressBookUnavailableError: LocalizedError {
        var errorDescription: String? {
            "This account's address book is not available right now (no password saved, or OWA Widget is still starting)."
        }
    }

    func findPeople(query: String, accountID: UUID) async throws -> [ResolvedAttendee] {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else { return [] }
        return try await withThrowingTaskGroup(of: [ResolvedAttendee].self) { group in
            group.addTask {
                try await provider.findPeople(query: query)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(40))
                throw FindPeopleTimeoutError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return [] }
            return first
        }
    }

    /// Someone's place in the organization chart; `nil` when the address book does not know them.
    func organizationHierarchy(email: String, accountID: UUID) async throws -> OrgHierarchy? {
        try await addressBookLookup(accountID: accountID) { try await $0.organizationHierarchy(email: email) }
    }

    /// Title, department, office and manager of one person; `nil` when the address book does not know them.
    func personProfile(email: String, accountID: UUID) async throws -> PersonProfile? {
        try await addressBookLookup(accountID: accountID) { try await $0.personProfile(email: email) }
    }

    /// One address book request with the same 40-second limit as a people search. Without a
    /// provider (still starting, no saved password) it throws rather than answering `nil`: that
    /// would read as "not in the address book", and the MCP tools remember it for a day.
    private func addressBookLookup<Value: Sendable>(
        accountID: UUID,
        _ request: @escaping @Sendable (any CalendarProvider) async throws -> Value?
    ) async throws -> Value? {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else {
            throw AddressBookUnavailableError()
        }
        return try await withThrowingTaskGroup(of: Value?.self) { group in
            group.addTask { try await request(provider) }
            group.addTask {
                try await Task.sleep(for: .seconds(40))
                throw FindPeopleTimeoutError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return nil }
            return first
        }
    }

    /// Free/busy for arbitrary mailboxes, used by the colleagues section.
    ///
    /// One call carries every address, so watching five people costs one request rather than five.
    func userAvailability(
        emails: [String],
        from start: Date,
        to end: Date,
        accountID: UUID
    ) async throws -> [AttendeeAvailability] {
        guard !emails.isEmpty else { return [] }
        guard let provider = providers.first(where: { $0.account.id == accountID }) else {
            throw CalendarProviderError.notSupported
        }
        return try await provider.getUserAvailability(emails: emails, from: start, to: end)
    }

    /// The user's own address in that account (Exchange resolves it from the login once and
    /// caches it). `nil` when the account has none or the address book does not know it.
    func ownEmail(accountID: UUID) async throws -> String? {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else { return nil }
        return try await provider.resolveOrganizerSMTPEmail()
    }

    func findFreeSlots(
        requiredEmails: [String],
        optionalEmails: [String] = [],
        range: DateInterval,
        displayRange: DateInterval? = nil,
        durationMinutes: Int,
        accountID: UUID,
        workHours: MeetingFreeSlotCalculator.WorkHours = .standard,
        ignoreAttendeesWithoutData: Bool = false
    ) async throws -> (slots: [FreeSlot], attendeeAvailability: [AttendeeAvailability], optionalAvailability: [AttendeeAvailability], organizerAvailability: AttendeeAvailability?, organizerEvents: [CalendarEvent]) {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else { return ([], [], [], nil, []) }

        let cal = AppTimeZone.calendar
        let (requestStart, requestEnd) = UserAvailabilityRequestWindow.bounds(
            for: displayRange ?? range,
            referenceNow: clock(),
            calendar: cal
        )

        // Include organizer's own availability by resolving their SMTP email from the domain login.
        // Optional attendees are fetched in the same GetUserAvailability call (one round-trip),
        // but they only feed the hover-tooltip in the slot grid — never the slot search/ranking.
        let organizerSMTP = try? await provider.resolveOrganizerSMTPEmail()
        var allEmails = requiredEmails
        for email in optionalEmails where !allEmails.contains(email) {
            allEmails.append(email)
        }
        if let smtp = organizerSMTP, !allEmails.contains(smtp) {
            allEmails.insert(smtp, at: 0)
        }

        let availability: [AttendeeAvailability]
        if allEmails.isEmpty {
            availability = []
        } else {
            availability = try await provider.getUserAvailability(emails: allEmails, from: requestStart, to: requestEnd)
        }

        // Split returned rows into three buckets by email. Required participates in slot search,
        // optional is tooltip-only, organizer is its own variable used as a slot blocker.
        let requiredSet = Set(requiredEmails)
        let optionalSet = Set(optionalEmails)
        var attendeeAvailability: [AttendeeAvailability] = []
        var optionalAvailability: [AttendeeAvailability] = []
        var organizerAvailability: AttendeeAvailability? = nil
        for row in availability {
            if let smtp = organizerSMTP, row.email == smtp {
                organizerAvailability = row
            } else if requiredSet.contains(row.email) {
                attendeeAvailability.append(row)
            } else if optionalSet.contains(row.email) {
                optionalAvailability.append(row)
            }
        }

        // Treat as a real conflict on the organizer's calendar: anything that's on the calendar AND
        // the organizer hasn't declined / wasn't cancelled. Crucially, this keeps `.notResponded` —
        // those are invites pending the organizer's reply that the availability API often reports
        // as "free" (since the user hasn't accepted yet), but the organizer is realistically blocked.
        let organizerEvents = events.filter { ev in
            ev.accountID == accountID
                && !ev.isCancelled
                && ev.responseType != .declined
        }
        // A required attendee Exchange has nothing on (all "4": outside the organization, no
        // permission) would otherwise block every slot. The MCP tool reports them separately.
        let slotAvailability = ignoreAttendeesWithoutData
            ? attendeeAvailability.filter { !Self.hasNoData($0) }
            : attendeeAvailability
        let slots = MeetingFreeSlotCalculator.compute(
            from: slotAvailability,
            optionalAvailability: optionalAvailability,
            organizerAvailability: organizerAvailability,
            organizerEvents: organizerEvents,
            range: range,
            durationMinutes: durationMinutes,
            referenceNow: clock(),
            workHours: workHours
        )
        return (slots: slots, attendeeAvailability: attendeeAvailability, optionalAvailability: optionalAvailability, organizerAvailability: organizerAvailability, organizerEvents: organizerEvents)
    }

    /// Exchange has no free/busy for this mailbox: every interval is "4".
    static func hasNoData(_ availability: AttendeeAvailability) -> Bool {
        availability.mergedFreeBusy.allSatisfy { $0 == "4" }
    }

    func createMeeting(
        title: String,
        agenda: RichText,
        location: String = "",
        slot: FreeSlot,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee] = [],
        accountID: UUID
    ) async throws {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else {
            throw OWAError.authenticationFailed("Account not found")
        }
        // Не пытаемся создать встречу, если синк заблокирован: отвергнутые creds (риск
        // lockout AD) ИЛИ недоверенный сертификат сервера.
        if syncStatus.blocksSync {
            throw OWAError.httpError(401, "Authentication or certificate trust required")
        }
        do {
            try await provider.createMeeting(
                title: title,
                agenda: agenda,
                location: location,
                start: slot.start,
                end: slot.end,
                requiredAttendees: requiredAttendees,
                optionalAttendees: optionalAttendees
            )
        } catch {
            applyBlockingError(error, context: "createMeeting")
            throw error
        }
        syncNow()
    }

    /// Cancels, declines or deletes one meeting in Exchange, then drops it from `events` at once
    /// so the popover does not keep showing it until the sync that follows.
    func removeMeeting(_ event: CalendarEvent, mode: MeetingRemovalMode, message: String = "") async throws {
        try await sendRemoval(event, mode: mode, message: message)
        log.info("removeMeeting succeeded mode=\(mode.rawValue, privacy: .public)")
        forgetRemoved([event.id])
        syncNow()
    }

    /// One removal request, behind the same gate as creating a meeting: a rejected password (AD
    /// lockout risk) or an untrusted server certificate stops every request.
    private func sendRemoval(_ event: CalendarEvent, mode: MeetingRemovalMode, message: String) async throws {
        guard let provider = providers.first(where: { $0.account.id == event.accountID }) else {
            throw CalendarProviderError.notSupported
        }
        if syncStatus.blocksSync {
            throw OWAError.httpError(401, "Authentication or certificate trust required")
        }
        do {
            try await provider.removeMeeting(event, mode: mode, message: message)
        } catch {
            applyBlockingError(error, context: "removeMeeting")
            throw error
        }
    }

    /// Takes removed meetings off the screen now, not after a sync that may fail: the timeline,
    /// the invitation panel and the ✉︎N count.
    private func forgetRemoved(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        events.removeAll { ids.contains($0.id) }
        invitationAlerts.reconcile(with: events)
        if invitationAlertsEnabled {
            invitationTracker.refreshUnhandled(events: events, now: clock())
            unhandledInvitationIDs = invitationTracker.unhandledEventIDs
        }
    }

    // MARK: - Cancelled meetings

    /// "Delete from calendar" applies: a cancelled meeting in an Exchange calendar that takes
    /// changes. Past ones too. Nobody is told, and the meeting can be restored from "Deleted
    /// Items". A meeting the user organizes counts only by Exchange's flag: they may have titled
    /// it "Cancelled: …" themselves, and the attendees know nothing of a cancellation.
    func canDeleteCancelled(_ event: CalendarEvent) -> Bool {
        guard event.changeKey != nil, accountType(for: event.accountID) == .owa else { return false }
        return event.isOrganizer || event.responseType == .organizer ? event.isCancelled : event.isEffectivelyCancelled
    }

    /// What "Delete all cancelled" removes: only meetings Exchange itself marks as cancelled, in
    /// the loaded window. A folded series counts once.
    var deletableCancelledEvents: [CalendarEvent] {
        events.filter { $0.isCancelled && canDeleteCancelled($0) }.sorted { $0.startDate < $1.startDate }
    }

    /// Deletes cancelled meetings one after another, silently, with a single sync at the end.
    ///
    /// A series whose loaded occurrences are all cancelled goes as a whole through its master,
    /// when the master says the series is cancelled: occurrence by occurrence would leave those
    /// outside the window, and they would return a week later. Stops at a rejected password or
    /// an untrusted certificate: repeating leads to an AD lockout.
    @discardableResult
    func deleteCancelled(_ targets: [CalendarEvent]) async -> CancelledDeletionResult {
        var seen = Set<String>()
        let queue = targets.filter { seen.insert($0.id).inserted && canDeleteCancelled($0) }
        var removed = Set<String>()
        var doneSeries = Set<String>()
        var failure: Error?
        for event in queue where !removed.contains(event.id) {
            if let series = event.seriesID, doneSeries.contains("\(event.accountID)|\(series)") { continue }
            do {
                if let ids = try await deleteCancelledSeriesIfWhole(event) {
                    removed.formUnion(ids)
                    if let series = event.seriesID { doneSeries.insert("\(event.accountID)|\(series)") }
                } else {
                    try await sendRemoval(event, mode: .deleteSilently, message: "")
                    removed.insert(event.id)
                }
            } catch {
                failure = error
                log.error("deleteCancelled failed: \(error.localizedDescription, privacy: .private)")
                if Self.stopsRetries(error) || syncStatus.blocksSync { break }
            }
        }
        let deletedCount = queue.filter { removed.contains($0.id) }.count
        log.info("deleteCancelled deleted=\(deletedCount, privacy: .public)/\(queue.count, privacy: .public)")
        forgetRemoved(removed)
        if !removed.isEmpty { syncNow() }
        return CancelledDeletionResult(
            requested: queue.count,
            deleted: deletedCount,
            removedIDs: removed,
            failure: failure.map(CancelledDeletionResult.Failure.init)
        )
    }

    /// The ids taken off the calendar when the whole series went; `nil` when only this occurrence
    /// should be deleted.
    private func deleteCancelledSeriesIfWhole(_ event: CalendarEvent) async throws -> Set<String>? {
        guard let series = event.seriesID,
              let provider = providers.first(where: { $0.account.id == event.accountID })
        else { return nil }
        let loaded = events.filter { $0.accountID == event.accountID && $0.seriesID == series }
        guard loaded.count > 1, loaded.allSatisfy(\.isCancelled) else { return nil }
        if syncStatus.blocksSync {
            throw OWAError.httpError(401, "Authentication or certificate trust required")
        }
        do {
            guard try await provider.deleteCancelledSeries(of: event) else { return nil }
        } catch {
            applyBlockingError(error, context: "deleteCancelledSeries")
            throw error
        }
        return Set(loaded.map(\.id))
    }

    /// A rejected password or an untrusted certificate: no further request until the user acts.
    nonisolated static func stopsRetries(_ error: Error) -> Bool {
        OWAError.isAuthError(error)
            || OWAError.untrustedCertificateInfo(from: error) != nil
            || OWAError.loginHostApprovalInfo(from: error) != nil
    }

    // MARK: - Changes for MCP

    /// Compares each fetched account with its previous fetch. An account fetched for the first
    /// time in this run is a baseline: nothing is known about what changed before it.
    private func recordChanges(_ fetched: [UUID: [CalendarEvent]], window: DateInterval) {
        var changes: [MCPChange] = []
        var baseline = false
        for (accountID, batch) in fetched.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            if let previous = lastFetched[accountID] {
                changes += CalendarChangeDetector.changes(
                    old: previous.events,
                    oldWindow: previous.window,
                    new: batch,
                    newWindow: window
                ).map(MCPChange.calendar)
            } else {
                baseline = true
            }
            lastFetched[accountID] = (batch, window)
        }
        let known = Set(providers.map(\.account.id))
        lastFetched = lastFetched.filter { known.contains($0.key) }
        if baseline { changeFeed.markCalendarBaseline() }
        changeFeed.append(changes)
    }

    // MARK: - Meeting response

    func respondToMeeting(_ passedEvent: CalendarEvent, action: MeetingResponseAction) async throws {
        // The caller's copy may predate the last sync (a card left open, an invitation row): the
        // calendar's own is the one that knows about a cancellation.
        let event = events.first { $0.id == passedEvent.id } ?? passedEvent
        // Exchange refuses it anyway (ErrorCalendarIsCancelledForAccept). Stopping here keeps the
        // optimistic answer off the timeline and tells the user why, whichever path asked: the
        // meeting card, an old invitation email, the invitation panel or "Overview".
        guard !event.isCancelled else { throw CalendarProviderError.meetingCancelled }
        guard let provider = providers.first(where: { $0.account.id == event.accountID }) else {
            #if DEBUG
            DiagnosticLog.event("respondToMeeting: no provider for account, providers=\(providers.count)")
            #endif
            return
        }
        #if DEBUG
        DiagnosticLog.event("respondToMeeting start action=\(action) hasChangeKey=\(event.changeKey != nil)")
        #endif

        let optimisticType: MeetingResponseType
        switch action {
        case .accept:    optimisticType = .accepted
        case .tentative: optimisticType = .tentative
        case .decline:   optimisticType = .declined
        }

        applyResponseType(optimisticType, to: event.id)
        let answer = beginAnswer(optimisticType, eventIDs: [event.id], accountID: event.accountID)
        do {
            // RSVP runs here without a parallel TaskGroup timeout: URLSession already applies
            // `timeoutIntervalForRequest` on the EWS request, and an extra in-process race can
            // cancel the in-flight task and surface URLError.networkConnectionLost (-1005).
            try await provider.respondToMeeting(event, action: action)
            confirmAnswer(answer, eventIDs: [event.id])
            log.info("respondToMeeting succeeded eventID=\(event.id, privacy: .public)")
            #if DEBUG
            DiagnosticLog.event("respondToMeeting succeeded")
            #endif
        } catch {
            #if DEBUG
            DiagnosticLog.event("respondToMeeting failed error=\((error as NSError).domain)#\((error as NSError).code)")
            #endif
            dropAnswer(answer, eventIDs: [event.id])
            applyResponseType(event.responseType, to: event.id)
            if case CalendarProviderError.meetingCancelled = error {
                // Cancelled since the last sync: fetch the cancellation, so the card and the lists
                // stop offering an answer.
                syncNow()
            }
            applyBlockingError(error, context: "respondToMeeting")
            log.error("respondToMeeting failed eventID=\(event.id, privacy: .public) error=\(error.localizedDescription, privacy: .private)")
            throw error
        }
    }

    /// The answer of MCP `respond_to_meeting`: `RespondToCalendarEvent` with a scope, a note and
    /// the choice of telling the organizer. The popover shows the new answer at once — on every
    /// occurrence of the series in memory for a series answer, then syncs to bring back the
    /// occurrences Exchange left alone — and goes back to the old one if Exchange refuses. The caller (the MCP tool) counts the request against its own budget and
    /// reports failures to the circuit breaker.
    func respondToCalendarEvent(_ passedEvent: CalendarEvent, action: MeetingResponseAction, series: Bool, notes: String, sendResponse: Bool) async throws {
        // Same guard as `respondToMeeting`: a series answer, a silent one or one with a comment
        // comes this way (the invitation panel with its bell off, the card's series answer).
        let event = events.first { $0.id == passedEvent.id } ?? passedEvent
        guard !event.isCancelled else { throw CalendarProviderError.meetingCancelled }
        guard let provider = providers.first(where: { $0.account.id == event.accountID }) else {
            throw CalendarProviderError.notSupported
        }
        let type: MeetingResponseType
        switch action {
        case .accept: type = .accepted
        case .tentative: type = .tentative
        case .decline: type = .declined
        }
        let affected = series
            ? events.filter { $0.accountID == event.accountID && $0.seriesID != nil && $0.seriesID == event.seriesID }
            : events.filter { $0.id == event.id }
        let previous = affected.map { ($0.id, $0.responseType) }
        for item in affected { applyResponseType(type, to: item.id) }
        let affectedIDs = affected.map(\.id)
        let answer = beginAnswer(type, eventIDs: affectedIDs, accountID: event.accountID)
        do {
            try await provider.respondToCalendarEvent(event, action: action, series: series, notes: notes, sendResponse: sendResponse)
            confirmAnswer(answer, eventIDs: affectedIDs)
            log.info("respondToCalendarEvent succeeded eventID=\(event.id, privacy: .public) series=\(series, privacy: .public) send=\(sendResponse, privacy: .public)")
            // Exchange leaves occurrences answered one by one with their own answer, which the
            // optimistic update above overwrote: a sync shows what the series really holds.
            if series { syncNow() }
        } catch {
            dropAnswer(answer, eventIDs: affectedIDs)
            for (id, old) in previous { applyResponseType(old, to: id) }
            if case CalendarProviderError.meetingCancelled = error { syncNow() }
            log.error("respondToCalendarEvent failed eventID=\(event.id, privacy: .public) error=\(error.localizedDescription, privacy: .private)")
            throw error
        }
    }

    /// An answer from the app's own interface. A plain answer to one occurrence keeps the EWS
    /// request; a series answer, a silent one or one with a comment goes through
    /// `RespondToCalendarEvent`. Either way the popover shows the new answer at once and goes
    /// back to the old one if Exchange refuses; an auth or trust failure suspends sync as for any
    /// other action.
    func reply(to event: CalendarEvent, action: MeetingResponseAction, options: MeetingReplyOptions) async throws {
        guard options.needsCalendarEventRequest else {
            try await respondToMeeting(event, action: action)
            return
        }
        do {
            try await respondToCalendarEvent(
                event,
                action: action,
                series: options.series,
                notes: options.effectiveComment,
                sendResponse: options.notifyOrganizer
            )
        } catch {
            applyBlockingError(error, context: "reply")
            throw error
        }
    }

    /// Answers an invitation row that may fold several meetings: one series answer when they are
    /// occurrences of one series, otherwise each meeting in turn (stopping at the first failure).
    /// Returns whether it went as one series answer, for the line that tells the user what happened.
    @discardableResult
    func reply(toInvitation events: [CalendarEvent], action: MeetingResponseAction, notifyOrganizer: Bool) async throws -> Bool {
        guard let first = events.first else { return false }
        if MeetingReplyScope.isSingleSeries(events) {
            try await reply(to: first, action: action, options: MeetingReplyOptions(series: true, notifyOrganizer: notifyOrganizer))
            return true
        }
        for event in events {
            try await reply(to: event, action: action, options: MeetingReplyOptions(notifyOrganizer: notifyOrganizer))
        }
        return false
    }

    /// Asks the detail card of this meeting to open with the comment field ready ("With a
    /// comment…" in the inbox column). The card clears it once it has taken it.
    @Published var replyCommentRequestEventID: String?

    /// Accounts that have a provider now, in provider order: those whose calendar can be read.
    var readableAccounts: [CalendarAccount] {
        providers.map(\.account)
    }

    /// One account's meetings in a period, straight from its provider, for the MCP server's
    /// reads outside the sync window. Nothing is kept: `events`, the disk cache and
    /// `eventCoverage` stay as the last sync left them, and so do the invitation tracker and
    /// reminders, which must only ever see the sync window.
    func fetchEventsOutsideSync(accountID: UUID, from start: Date, to end: Date) async throws -> [CalendarEvent] {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else {
            throw CalendarProviderError.notSupported
        }
        return try await provider.fetchEvents(from: start, to: end)
    }

    /// Lazily loads attendees and the full agenda for a meeting (one `GetCalendarEvent` request)
    /// and caches both back onto the event in `events`. Returns the cached payload immediately if
    /// already loaded, so re-opening the same meeting performs no network request until the next
    /// sync replaces the event.
    ///
    /// Like every request to Exchange, it stops at a blocked sync and feeds the circuit breaker, so
    /// callers must not report the error again: an ambiguous 401 would count twice.
    func loadDetails(for event: CalendarEvent) async throws -> CalendarEventDetails {
        if let cached = events.first(where: { $0.id == event.id }), let attendees = cached.detailedAttendees,
           // Details cached by a version that did not read attachments: load them once more.
           cached.detailedAttachments != nil || accountType(for: cached.accountID) != .owa {
            return CalendarEventDetails(
                attendees: attendees, body: cached.fullBody, bodyHTML: cached.fullBodyHTML, icalUID: cached.icalUID,
                attachments: cached.detailedAttachments
            )
        }
        guard let provider = providers.first(where: { $0.account.id == event.accountID }) else {
            throw CalendarProviderError.notSupported
        }
        // Calendars on this Mac make no requests: a blocked Exchange account does not concern them.
        let isRemote = provider.account.accountType != .eventKit
        guard !isRemote || !syncStatus.blocksSync else { throw MailError.blocked(MailService.blockedMessage) }
        let details: CalendarEventDetails
        do {
            details = try await provider.fetchDetails(for: event)
        } catch {
            if isRemote { reportExternalRequestFailure(error, context: "meeting.details") }
            throw error
        }
        if let idx = events.firstIndex(where: { $0.id == event.id }) {
            events[idx] = events[idx].withDetails(details)
        }
        return details
    }

    /// Downloads a file attached to a meeting into `destination`, replacing a file there. Goes
    /// through the meeting's own account and does not need mail to be on: the file belongs to
    /// the calendar the user already sees. An attached message cannot be downloaded.
    func saveAttachment(_ info: MailAttachmentInfo, of event: CalendarEvent, to destination: URL) async throws {
        guard !info.isItemAttachment, let provider = mailProvider(accountID: event.accountID) else {
            throw MailError.notSupported
        }
        // A rejected password (AD lockout risk) or an untrusted certificate stops every request.
        guard !syncStatus.blocksSync else { throw MailError.blocked(MailService.blockedMessage) }
        do {
            try await provider.mailAttachmentFile(id: info.id, to: destination)
        } catch {
            reportExternalRequestFailure(error, context: "meeting.attachment")
            throw error
        }
    }

    /// Records an answer on its way to Exchange; returns the token that confirms or drops it.
    private func beginAnswer(_ type: MeetingResponseType, eventIDs: [String], accountID: UUID) -> Int {
        nextAnswerToken += 1
        for id in eventIDs {
            unsettledAnswers[id] = UnsettledAnswer(token: nextAnswerToken, accountID: accountID, type: type, confirmedAtSyncID: nil)
        }
        return nextAnswerToken
    }

    /// Exchange took the answer: the syncs started from now on see it.
    private func confirmAnswer(_ token: Int, eventIDs: [String]) {
        for id in eventIDs where unsettledAnswers[id]?.token == token {
            unsettledAnswers[id]?.confirmedAtSyncID = nextSyncID
        }
    }

    /// Exchange refused the answer: no sync may bring it back. A later answer to the same
    /// meeting has its own token and stays.
    private func dropAnswer(_ token: Int, eventIDs: [String]) {
        for id in eventIDs where unsettledAnswers[id]?.token == token {
            unsettledAnswers[id] = nil
        }
    }

    /// The meeting as sync `syncID` fetched it, with the user's answer when that sync may have
    /// been too early to see it: the answer is still on its way, or Exchange confirmed it after
    /// the sync started.
    private func keepingUnsettledAnswer(_ event: CalendarEvent, syncID: Int) -> CalendarEvent {
        guard let answer = unsettledAnswers[event.id], answer.accountID == event.accountID,
              answer.confirmedAtSyncID.map({ $0 >= syncID }) ?? true,
              event.responseType != answer.type
        else { return event }
        return event.withResponseType(answer.type)
    }

    /// Forgets the answers sync `syncID` speaks for: confirmed before it started, on an account
    /// it fetched. From here on Exchange has the final word, so an answer changed elsewhere
    /// (Outlook, the phone) shows as it is. Answers of a removed account go too.
    ///
    /// Syncs can overlap (the scheduler and a provider rebuild do not wait for a running one),
    /// and a newer one may end first: an answer stays while an older sync, which may not have
    /// seen it, is still running, or that sync would write the old answer once it ends.
    private func settleAnswers(refreshedAccountIDs: Set<UUID>, knownAccountIDs: Set<UUID>, syncID: Int) {
        let olderRunning = activeSyncIDs.filter { $0 != syncID }.min()
        unsettledAnswers = unsettledAnswers.filter { _, answer in
            guard knownAccountIDs.contains(answer.accountID) else { return false }
            guard refreshedAccountIDs.contains(answer.accountID), let confirmed = answer.confirmedAtSyncID else { return true }
            if let olderRunning, olderRunning <= confirmed { return true }
            return confirmed >= syncID
        }
    }

    private func applyResponseType(_ type: MeetingResponseType, to eventID: String) {
        guard let idx = events.firstIndex(where: { $0.id == eventID }) else { return }
        events[idx] = events[idx].withResponseType(type)
        // An answer given from the detail card settles the matching row on the panel too.
        invitationAlerts.reconcile(with: events)
        if invitationAlertsEnabled {
            invitationTracker.refreshUnhandled(events: events, now: clock())
            unhandledInvitationIDs = invitationTracker.unhandledEventIDs
        }
    }

    /// Feeds a failure of a request made outside sync (mail, meeting details, the MCP server)
    /// into the same circuit breaker as sync. Without it an agent looping over meetings with a
    /// rejected password would keep submitting credentials — each OWA call re-authenticates once
    /// on 401/440 — and walk the domain account into an AD lockout.
    func reportExternalRequestFailure(_ error: Error, context: String) {
        applyBlockingError(error, context: context)
    }

    /// Exchange accounts whose mailbox the app can read, in account order.
    var mailAccounts: [CalendarAccount] {
        accounts.filter { $0.accountType.supportsMail }
    }

    /// The mail side of an account's provider: the same actor and network session as its calendar.
    func mailProvider(accountID: UUID) -> (any MailProvider)? {
        providers.first { $0.account.id == accountID } as? any MailProvider
    }

    /// Account type behind an event's `accountID`, from the account list or, failing that, the
    /// provider that produced it.
    func accountType(for accountID: UUID) -> AccountType? {
        accounts.first { $0.id == accountID }?.accountType
            ?? providers.first { $0.account.id == accountID }?.account.accountType
    }

    /// Maps a request error onto a blocking sync status so the circuit breaker engages and
    /// the user gets an actionable state (re-enter password / re-trust the server) instead
    /// of repeated network calls against a rejecting or untrusted server.
    private func applyBlockingError(_ error: Error, context: String) {
        if let cert = OWAError.untrustedCertificateInfo(from: error) {
            syncStatus = .certificateTrustRequired(host: cert.host, fingerprint: cert.fingerprint)
            log.error("\(context, privacy: .public) suspended sync: untrusted certificate for \(cert.host, privacy: .public)")
        } else if let redirect = OWAError.loginHostApprovalInfo(from: error) {
            syncStatus = .loginHostApprovalRequired(
                configuredHost: redirect.configuredHost,
                loginHost: redirect.loginHost
            )
            log.error("\(context, privacy: .public) suspended sync: login redirected to an unapproved host")
        } else if OWAError.isAuthError(error) {
            // Route through the shared breaker so a transient 401 on an action doesn't hard-latch
            // the whole app — an ambiguous 401/440 latches only at the threshold, while a confirmed
            // logon-page rejection latches immediately. Leaves `lastAuthProbeAt` correctly
            // initialised for the auto-probe.
            if registerAuthFailure(isProbe: false, definitive: OWAError.isDefinitiveAuthRejection(error)) {
                log.error("\(context, privacy: .public) suspended sync: auth error (failures=\(self.consecutiveAuthFailures, privacy: .public)) — \(error.localizedDescription, privacy: .private)")
            } else {
                log.warning("\(context, privacy: .public) transient auth failure \(self.consecutiveAuthFailures, privacy: .public)/\(self.authFailureThreshold, privacy: .public)")
            }
        }
    }

    func openJoinURL(for event: CalendarEvent) {
        guard let url = event.joinURLForActions else { return }
        MeetingURLOpener.open(url)
    }

    func openJoinURL(for reminderItem: MeetingReminderItem) {
        guard let url = reminderItem.joinURL else { return }
        MeetingURLOpener.open(url)
    }

    #if DEBUG
    /// Latches the auth circuit breaker immediately so the popover's "wrong password" UI
    /// (status text + footer/errorState "retry" buttons + tooltip) can be inspected live
    /// without provoking a real 401 (and the AD-lockout risk that comes with it).
    func debugForceAuthBlock() {
        consecutiveAuthFailures = authFailureThreshold
        syncStatus = .authenticationRequired
        lastAuthProbeAt = clock()
        log.info("DEBUG: forced auth block")
    }

    /// Feeds one simulated auth failure through the real breaker path, so you can watch it
    /// stay transient on the first failure and latch on the next (threshold behaviour).
    func debugSimulateAuthFailure() {
        if registerAuthFailure(isProbe: false, definitive: false) {
            log.info("DEBUG: simulated auth failure → latched")
        } else {
            syncStatus = events.isEmpty
                ? .error("debug auth failure")
                : .offlineCached("debug auth failure")
            log.info("DEBUG: simulated auth failure \(self.consecutiveAuthFailures, privacy: .public)/\(self.authFailureThreshold, privacy: .public) (transient)")
        }
    }

    func triggerTestReminderNow() {
        let now = Date()
        let start = now.addingTimeInterval(5 * 60)
        let end = start.addingTimeInterval(30 * 60)
        let accountID = accounts.first?.id ?? UUID()
        let event = CalendarEvent(
            id: "debug-reminder-\(UUID().uuidString)",
            title: "Debug reminder",
            startDate: start,
            endDate: end,
            location: "Online",
            bodyPreview: "Debug flow",
            joinURL: URL(string: "https://example.com/join"),
            platform: .teams,
            isAllDay: false,
            organizer: "OWA Widget",
            accountID: accountID
        )

        Task {
            let loc = notificationLocalization
            let lead = notificationLeadMinutes
            let sound = meetingReminderSound
            customMeetingReminders.reschedule(events: [event], leadMinutes: lead, localization: loc, sound: sound)
        }
    }

    /// Shows the invitation panel for the first meetings on the calendar, to check its layout
    /// without waiting for a real invitation. RSVP buttons act on real events, so they are only
    /// offered where the meeting genuinely awaits an answer.
    func debugPresentTestInvitations() {
        let now = clock()
        let upcoming = events.filter { $0.endDate > now && !$0.isAllDay }.prefix(3)
        let alerts = upcoming.enumerated().map { index, event in
            MeetingInvitationAlert(
                change: index == 1
                    ? .rescheduled(previousStart: event.startDate.addingTimeInterval(-3600), previousEnd: event.endDate.addingTimeInterval(-3600))
                    : (index == 2 ? .cancelled : .invited),
                eventIDs: [event.id],
                accountID: event.accountID,
                title: event.title,
                organizer: event.organizer,
                startDate: event.startDate,
                endDate: event.endDate,
                isAllDay: event.isAllDay
            )
        }
        invitationAlerts.present(alerts, events: events, localization: invitationLocalization, sound: meetingReminderSound)
        // Preview the badge too, in memory only: the tracker's persisted state stays untouched.
        for alert in alerts where alert.change == .invited {
            if let event = events.first(where: { $0.id == alert.representativeEventID }),
               MeetingInvitationPolicy.isAwaitingResponse(event, now: now) {
                unhandledInvitationIDs.insert(event.id)
            }
        }
    }
    #endif

    // MARK: - Internal

    func rebuildProviders() async {
        var built: [any CalendarProvider] = []
        var needingPassword: [CalendarAccount] = []
        for account in accounts {
            switch account.accountType {
            case .owa:
                // Only credential-backed accounts need a Keychain entry, and a missing one is a
                // real failure for them: the provider cannot authenticate without it.
                guard let password = passwordFor(account) else {
                    log.warning("No usable password in Keychain for account \(account.displayName) — skipping")
                    needingPassword.append(account)
                    continue
                }
                if let provider = try? OWACalendarProvider(account: account, password: password) {
                    built.append(provider)
                } else {
                    log.error("Failed to initialise OWACalendarProvider for \(account.displayName)")
                }
            case .googleCalendar:
                built.append(GoogleCalendarProvider(account: account))
            case .eventKit:
                built.append(EventKitCalendarProvider(account: account, store: eventKitStore))
            }
        }
        providers = built
        accountsNeedingPassword = needingPassword
        providerGeneration += 1
        updateEventStoreObservation()
        DiagnosticLog.event(
            "CalendarService providers rebuilt count=\(built.count) accounts=\(accounts.count)"
        )
        // A provider rebuild means the user explicitly updated credentials or re-trusted
        // the server — lift any auth / certificate-trust block and reset the breaker.
        if syncStatus.blocksSync {
            syncStatus = .idle
        }
        consecutiveAuthFailures = 0
        lastAuthProbeAt = nil
        await performSync(trigger: "rebuildProviders")
    }

    /// Subscribes to system calendar changes while at least one EventKit account exists.
    ///
    /// The poll interval is the wrong instrument here: EventKit is a local database, and the
    /// system decides when it talks to Google. `EKEventStoreChanged` is the moment that database
    /// actually changed, so accepting a meeting on the phone shows up here in seconds instead of
    /// on the next tick.
    private func updateEventStoreObservation() {
        let needsObserver = accounts.contains { $0.accountType == .eventKit }

        if needsObserver, eventStoreChangeObserver == nil {
            eventStoreChangeObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // The capture has to be on *this* closure. A `[weak self]` on the inner Task
                // still needs the enclosing block to hold `self` to form it, and NotificationCenter
                // owns that block — so the service would never deallocate.
                Task { @MainActor in
                    self?.scheduleEventStoreRefresh()
                }
            }
            log.info("Subscribed to EKEventStoreChanged")
        } else if !needsObserver, let observer = eventStoreChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            eventStoreChangeObserver = nil
            eventStoreChangeDebounce?.cancel()
            eventStoreChangeDebounce = nil
            log.info("Unsubscribed from EKEventStoreChanged")
        }
    }

    /// Debounced because a single sync pass in the Calendar daemon fires the notification
    /// repeatedly — once per changed calendar — and each one would otherwise start a full sync.
    private func scheduleEventStoreRefresh() {
        eventStoreChangeDebounce?.cancel()
        eventStoreChangeDebounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            // Only the EventKit providers. This trigger fires whenever the system Calendar
            // daemon touches its database — several times an hour on an active account, and at
            // times nobody here controls. Running a full sync would put a network request to the
            // Exchange server behind every one of them, ignoring `syncInterval` and the request
            // gate that exist precisely to keep that server unhammered.
            await self?.performSync(trigger: "eventStoreChanged", limitedTo: [.eventKit])
        }
    }

    private func startScheduler() async {
        let interval = syncInterval
        await scheduler.start(interval: interval) { [weak self] in
            await self?.performSync(trigger: "scheduler")
        }
    }

    /// - Parameter limitedTo: when set, only providers of these account types are fetched.
    ///   Events of the untouched accounts are preserved, not dropped.
    private func performSync(trigger: String, limitedTo accountTypes: Set<AccountType>? = nil) async {
        nextSyncID += 1
        let syncID = nextSyncID
        let activeBefore = activeSyncIDs.count
        activeSyncIDs.insert(syncID)
        if accountTypes == nil {
            // Only full syncs stamp the gate. It throttles manual refreshes to keep bursts from
            // amplifying OWA faults, and a partial sync generates no OWA traffic to throttle —
            // stamping it would silently turn the user's "sync now" into a no-op for 15 seconds
            // because a system calendar change happened to fire.
            syncRequestGate.recordSyncStarted(at: Date())
        }
        log.info(
            "Sync \(syncID, privacy: .public) started trigger=\(trigger, privacy: .public) providers=\(self.providers.count, privacy: .public) activeBefore=\(activeBefore, privacy: .public)"
        )
        defer {
            activeSyncIDs.remove(syncID)
            log.info(
                "Sync \(syncID, privacy: .public) finished activeRemaining=\(self.activeSyncIDs.count, privacy: .public)"
            )
        }

        guard !providers.isEmpty else {
            syncStatus = .idle
            log.info("Sync \(syncID, privacy: .public) skipped: no providers")
            customMeetingReminders.cancelAll(closeActiveReminder: true)
            await notificationService.removeAllPendingMeetingNotifications()
            return
        }

        let activeProviders = accountTypes.map { allowed in
            providers.filter { allowed.contains($0.account.accountType) }
        } ?? providers

        if accountTypes != nil {
            guard !activeProviders.isEmpty else {
                log.info("Sync \(syncID, privacy: .public) skipped: no providers of the requested kind")
                return
            }
            // A partial sync must never speak for the accounts it did not touch. Letting one run
            // while a block is latched would end with the success path resetting
            // `consecutiveAuthFailures` — clearing an Exchange wrong-password latch because a
            // local calendar read went fine, and handing the AD lockout risk straight back.
            guard !syncStatus.blocksSync else {
                log.info("Sync \(syncID, privacy: .public) skipped: partial sync while sync is blocked")
                return
            }
        }

        // Circuit breaker. A certificate-trust problem can't self-heal — it needs explicit
        // user action — so stay fully suspended until rebuildProviders() lifts it.
        if syncStatus.isCertificateTrustRequired {
            log.info("Sync \(syncID, privacy: .public) skipped: certificate trust required")
            return
        }

        // Neither can an unapproved login host: the answer is a decision only the user can make,
        // and retrying just re-runs a login that stops before it sends anything.
        if syncStatus.isLoginHostApprovalRequired {
            log.info("Sync \(syncID, privacy: .public) skipped: login host approval required")
            return
        }

        // An auth block may be transient (session blip, an AD lockout that has since
        // cleared), so don't retry on every scheduler tick — that risks a fresh lockout —
        // but do let a single probe through every `authProbeInterval` so it can recover on
        // its own. `isAuthBlockProbe` tells the catch handler to re-latch (not reset) if the
        // probe fails again.
        var isAuthBlockProbe = false
        if syncStatus.isAuthenticationRequired {
            let elapsed = clock().timeIntervalSince(lastAuthProbeAt ?? .distantPast)
            guard elapsed >= authProbeInterval else {
                log.info("Sync \(syncID, privacy: .public) skipped: auth block, next probe in \(Int((self.authProbeInterval - elapsed).rounded()), privacy: .public)s")
                return
            }
            lastAuthProbeAt = clock()
            isAuthBlockProbe = true
            log.info("Sync \(syncID, privacy: .public) auth-block probe attempt")
        }

        // Kept because `.syncing` overwrites it a line below: a partial run that succeeds must be
        // able to put a still-unresolved failure back rather than claim everything is fine.
        let statusBeforeSync = syncStatus
        syncStatus = .syncing

        let now = Date()
        // Use the display calendar so the fetched window's day boundaries align with the
        // timezone the UI groups events by ("today/tomorrow"), not the macOS system clock.
        // The boundaries are absolute `Date` instants; the wire format still formats them in
        // `TimeZone.current` to match the OWA `TimeZoneContext`.
        let calendar = AppTimeZone.calendar
        let todayStart = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -7, to: todayStart) ?? todayStart
        let end = calendar.date(byAdding: .day, value: 30, to: now) ?? now

        do {
            // Providers are fetched independently and their failures collected rather than
            // rethrown on the spot. Fail-fast was harmless while OWA was the only real provider;
            // with a second one a revoked calendar permission would abort the cycle mid-flight and
            // throw away a healthy Exchange account's freshly fetched events.
            //
            // Still ONE app-wide `syncStatus` and one breaker: the first failure is rethrown below
            // so the existing classification (certificate / login host / auth latching) runs
            // unchanged. What changed is that it now runs *after* the surviving events are in
            // place, so the catch block reports `offlineCached` over real data instead of `error`
            // over nothing. Per-account status remains the deferred "#5" review item.
            var fetchedByAccount: [UUID: [CalendarEvent]] = [:]
            var failures: [Error] = []

            let generation = providerGeneration
            let requestedAccounts = Set(accounts)
            await SyncDiagnostics.$syncID.withValue(syncID) {
                await withTaskGroup(of: (UUID, Result<[CalendarEvent], Error>).self) { group in
                    for provider in activeProviders {
                        let accountID = provider.account.id
                        group.addTask {
                            do {
                                return (accountID, .success(try await provider.fetchEvents(from: start, to: end)))
                            } catch {
                                return (accountID, .failure(error))
                            }
                        }
                    }
                    for await (accountID, result) in group {
                        switch result {
                        case .success(let batch): fetchedByAccount[accountID] = batch
                        case .failure(let error): failures.append(error)
                        }
                    }
                }
            }

            // A removed provider may have completed after its replacement was installed.
            guard generation == providerGeneration else { return }

            // Update before publishing events and computing invitation conflicts.
            // A provider that failed to initialize will be missing even on a clean pass.
            if !failures.isEmpty {
                confirmedAccounts = nil
            } else if accountTypes == nil {
                let allFetched = requestedAccounts.allSatisfy { fetchedByAccount[$0.id] != nil }
                confirmedAccounts = allFetched ? requestedAccounts : nil
            }
            #if DEBUG
            DebugTextLog.append("Calendar sync full=\(accountTypes == nil) failures=\(failures.count) verified=\(confirmedAccounts != nil)", to: "desktop.log")
            #endif

            // Nothing came back at all: leave both the in-memory events and the cache exactly as
            // they were. The catch block owns that case — it decides between showing what is
            // already on screen and restoring the disk snapshot — and writing an empty set here
            // would destroy the very snapshot it falls back to.
            if !fetchedByAccount.isEmpty {
                // Events are kept only for accounts that still have a provider and were not
                // refreshed in this pass — one that failed, or one a partial sync did not touch.
                //
                // The membership test matters: keying off "not refreshed" alone would also match
                // an account that no longer exists, and its meetings would then be merged back in
                // on every sync and written to the cache, outliving the account that produced them.
                let knownAccountIDs = Set(providers.map(\.account.id))
                let refreshedAccountIDs = Set(fetchedByAccount.keys)
                let retained = events.filter {
                    knownAccountIDs.contains($0.accountID) && !refreshedAccountIDs.contains($0.accountID)
                }

                // An answer this sync may have missed keeps the answer the user just gave;
                // `fetchedByAccount` itself stays as Exchange sent it, for `recordChanges`.
                let fetched = fetchedByAccount.values.flatMap { $0 }.map { keepingUnsettledAnswer($0, syncID: syncID) }
                settleAnswers(refreshedAccountIDs: refreshedAccountIDs, knownAccountIDs: knownAccountIDs, syncID: syncID)

                // Deduplicate by ID, then sort by start time
                var seen = Set<String>()
                events = (fetched + retained)
                    .filter { seen.insert($0.id).inserted }
                    .sorted { $0.startDate < $1.startDate }

                // Saved before any failure is surfaced: `events` already holds the complete
                // picture, and a failure that persists would otherwise freeze the cache at the
                // last fully clean sync — leaving the next launch to restore meetings from before
                // the problem started.
                eventCacheStore.save(events: events, rangeStart: start, rangeEnd: end)
                // Only a full pass in which every provider answered refreshes the whole calendar.
                // A partial (EventKit-only) pass, or one where Exchange failed while a local
                // calendar succeeded, leaves stale meetings on screen — and `data_as_of` exists
                // precisely to tell an MCP client that.
                if (accountTypes == nil && failures.isEmpty) || eventCoverage == nil {
                    eventCoverage = EventCoverage(start: start, end: end, refreshedAt: Date())
                }

                processInvitationChanges(refreshedAccountIDs: Set(fetchedByAccount.keys), windowEnd: end)
                recordChanges(fetchedByAccount, window: DateInterval(start: start, end: end))
            }

            if let failure = failures.first {
                throw failure
            }

            if accountTypes == nil {
                syncStatus = .lastSynced(Date())
                lastSyncFailedOnConnection = false
                consecutiveAuthFailures = 0
                lastAuthProbeAt = nil
                syncRequestGate.recordSyncSucceeded()
            } else if statusBeforeSync.isError || statusBeforeSync.isOfflineCached {
                // A partial run speaks only for the accounts it fetched. Reporting success here
                // would paper over an account it never touched — and, worse, clearing the breaker
                // would mean a local calendar read resets the counter that stops the app from
                // retrying rejected Exchange credentials into an AD lockout. With a threshold of
                // two, an interleaved partial sync would keep it at one forever.
                syncStatus = statusBeforeSync
            } else {
                syncStatus = .lastSynced(Date())
                lastSyncFailedOnConnection = false
            }
            log.info("Sync \(syncID, privacy: .public) complete events=\(self.events.count, privacy: .public)")

            await rescheduleMeetingRemindersForCurrentEvents()

        } catch {
            lastSyncFailedOnConnection = MailConnectivity.isConnectionError(error)
            if let certInfo = OWAError.untrustedCertificateInfo(from: error) {
                // Untrusted server certificate — suspend sync and surface an actionable
                // status so the user can re-trust the server (do NOT fail silently).
                syncStatus = .certificateTrustRequired(host: certInfo.host, fingerprint: certInfo.fingerprint)
                log.error("Sync \(syncID, privacy: .public) suspended: untrusted certificate for \(certInfo.host, privacy: .public)")
            } else if let redirect = OWAError.loginHostApprovalInfo(from: error) {
                // Same shape as the certificate case: suspend and surface something the user can
                // act on, rather than retrying a login that deliberately refused to send the
                // password.
                syncStatus = .loginHostApprovalRequired(
                    configuredHost: redirect.configuredHost,
                    loginHost: redirect.loginHost
                )
                log.error("Sync \(syncID, privacy: .public) suspended: login redirected to an unapproved host")
            } else if OWAError.isAuthError(error) {
                // Latching suspends the scheduler (preventing account lockout); a slow
                // auto-probe and the manual "retry" action can still lift it without the user
                // re-entering the password.
                if registerAuthFailure(isProbe: isAuthBlockProbe, definitive: OWAError.isDefinitiveAuthRejection(error)) {
                    log.error("Sync \(syncID, privacy: .public) suspended: auth error (failures=\(self.consecutiveAuthFailures, privacy: .public)) — \(error.localizedDescription, privacy: .private)")
                } else {
                    // Not latched yet — treat as transient: keep showing cached events and
                    // let the next scheduled cycle retry.
                    if events.isEmpty { loadCachedEvents() }
                    syncStatus = events.isEmpty
                        ? .error(error.localizedDescription)
                        : .offlineCached(error.localizedDescription)
                    log.warning("Sync \(syncID, privacy: .public) transient auth failure \(self.consecutiveAuthFailures, privacy: .public)/\(self.authFailureThreshold, privacy: .public)")
                }
            } else if isAuthBlockProbe {
                // The probe hit a non-auth error (network/server), so it could NOT confirm the
                // block has cleared. Stay latched and reschedule the next probe rather than
                // dropping to a non-blocking status (which would let the scheduler hammer the
                // rejected credentials on the very next tick).
                syncStatus = .authenticationRequired
                lastAuthProbeAt = clock()
                log.warning("Sync \(syncID, privacy: .public) auth-block probe failed with non-auth error — staying latched: \(error.localizedDescription, privacy: .private)")
            } else {
                if OWAError.isAbstractClassHTTPError(error) {
                    syncRequestGate.recordTransientFailure(at: Date())
                    log.warning("Sync \(syncID, privacy: .public) entered transient OWA cooldown")
                }
                if events.isEmpty { loadCachedEvents() }

                if events.isEmpty {
                    syncStatus = .error(error.localizedDescription)
                } else {
                    syncStatus = .offlineCached(error.localizedDescription)
                }
                log.error("Sync \(syncID, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            }
            await rescheduleMeetingRemindersForCurrentEvents()
        }
    }

    /// Compares the fresh calendar against the previous sync and raises the invitation panel for
    /// what changed. Runs only for accounts that were actually fetched, so a failed account never
    /// looks like a calendar where every meeting vanished and then reappeared.
    private func processInvitationChanges(refreshedAccountIDs: Set<UUID>, windowEnd: Date) {
        guard invitationAlertsEnabled else { return }
        let alerts = invitationTracker.process(
            events: events,
            refreshedAccountIDs: refreshedAccountIDs,
            windowEnd: windowEnd,
            now: clock()
        )
        unhandledInvitationIDs = invitationTracker.unhandledEventIDs
        invitationAlerts.reconcile(with: events)
        guard !alerts.isEmpty else { return }
        log.info("Invitation changes detected alerts=\(alerts.count, privacy: .public)")
        invitationAlerts.present(
            alerts,
            events: events,
            localization: invitationLocalization,
            sound: meetingReminderSound
        )
    }

    private func rescheduleMeetingRemindersForCurrentEvents() async {
        let generation = providerGeneration
        let lead = notificationLeadMinutes
        let loc = notificationLocalization
        let sound = meetingReminderSound

        await notificationService.removeAllPendingMeetingNotifications()
        guard generation == providerGeneration else { return }
        customMeetingReminders.reschedule(events: events, leadMinutes: lead, localization: loc, sound: sound)
    }

    // MARK: - Persistence

    /// Re-reads the account store, for the UI to offer after the user has granted Keychain access.
    ///
    /// Does nothing beyond re-reading while the store stays unreadable: the caller is meant to
    /// keep showing the explanatory screen rather than fall through to "add an account".
    func retryLoadingAccounts() {
        loadAccounts()
        guard !accountStoreUnreadable, !accounts.isEmpty else { return }
        loadCachedEvents()
        Task {
            await rebuildProviders()
            syncNow()
        }
    }

    private func loadAccounts() {
        guard let decoded = accountStore.load() else {
            accountStoreUnreadable = accountStore.lastLoadOutcome == .unreadable
            return
        }
        accountStoreUnreadable = false
        // Once per process: a password the user types after this must survive a later reload.
        if accountStore.servedLegacyValue, !legacyPasswordsForgotten {
            legacyPasswordsForgotten = true
            forgetPasswords(ofLegacyAccounts: decoded)
        }

        // Migrate legacy cleartext http:// server URLs to https://. Before HTTPS was
        // enforced these could be persisted; without migration they'd now fail to build a
        // provider (parseBaseURL throws) and sync would silently stop with no UI signal.
        var migrated = false
        accounts = decoded.map { account in
            guard account.serverURL.lowercased().hasPrefix("http://") else { return account }
            migrated = true
            var updated = account
            updated.serverURL = "https://" + account.serverURL.dropFirst("http://".count)
            return updated
        }
        if migrated {
            persistAccounts()
            log.info("Migrated legacy http:// account URL(s) to https://")
        }
    }

    private func loadCachedEvents() {
        // An unreadable account store is not evidence that accounts were deleted.
        // Leave the encrypted cache intact and try again after access is restored.
        guard !accountStoreUnreadable, !usesPersistedAccounts || !accounts.isEmpty,
              let snapshot = eventCacheStore.load() else { return }
        let allowed = Set(accounts.map(\.id))
        let visible = snapshot.events.filter { !usesPersistedAccounts || allowed.contains($0.accountID) }
        guard !visible.isEmpty || snapshot.events.isEmpty else { return }
        confirmedAccounts = nil
        events = visible.sorted { $0.startDate < $1.startDate }
        eventCoverage = EventCoverage(snapshot: snapshot)
    }

    /// Accounts read from the old cleartext `UserDefaults` key do not get the saved password.
    ///
    /// The password is looked up by account id alone, and the id can be read from the Keychain
    /// item's attributes without a prompt. So any process of the user could delete
    /// `accounts.enc`, write the old key with that id and its own server, and wait for a restart:
    /// the first sync would hand the domain password to that server. The move to the encrypted
    /// store shipped in v1.0.49; whoever comes from an older build types the password once more.
    private func forgetPasswords(ofLegacyAccounts legacy: [CalendarAccount]) {
        let ids = legacy.filter { $0.accountType.requiresPassword }.map(\.id)
        guard !ids.isEmpty else { return }
        for id in ids { forgetPassword(id) }
        log.warning("Accounts came from the legacy cleartext key; saved passwords removed")
        DiagnosticLog.event("Legacy accounts loaded, passwords removed count=\(ids.count)")
    }

    @discardableResult
    private func persistAccounts() -> Bool {
        let saved = accountStore.save(accounts)
        if !saved {
            log.error("Failed to persist accounts to the encrypted store")
            DiagnosticLog.event("Account persistence failed count=\(accounts.count)")
        }
        return saved
    }
}

/// The period `CalendarService.events` covers and when it was fetched.
struct EventCoverage: Equatable, Sendable {
    let start: Date
    let end: Date
    let refreshedAt: Date

    init(start: Date, end: Date, refreshedAt: Date) {
        self.start = start
        self.end = end
        self.refreshedAt = refreshedAt
    }

    init(snapshot: EventCacheSnapshot) {
        self.init(start: snapshot.rangeStart, end: snapshot.rangeEnd, refreshedAt: snapshot.savedAt)
    }

    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

struct EventFocusRequest: Equatable, Sendable {
    let eventID: String
    /// Distinguishes two requests for the same meeting, so opening it twice in a row still fires.
    let token = UUID()
}

enum CalendarServiceError: Error, LocalizedError {
    /// The encrypted account store could not be written — most likely the master key in the
    /// Keychain is unavailable because the user declined the authorization prompt.
    case accountPersistenceFailed
    /// The server or login changed and no password came with it.
    case passwordRequiredForNewServer

    var errorDescription: String? {
        switch self {
        case .accountPersistenceFailed:
            "Could not save the account. Allow OWAWidget to access your keychain and try again."
        case .passwordRequiredForNewServer:
            "Enter the password again: the server or login has changed."
        }
    }
}

private extension Double {
    var nonZero: Double? { self > 0 ? self : nil }
}
