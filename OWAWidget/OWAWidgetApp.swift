import SwiftUI
import UserNotifications
import AppKit

/// Keeps an object alive for the life of a view or app, like `@StateObject`, without redrawing
/// it when the object changes.
@MainActor
final class UnobservedObject<Value: AnyObject>: ObservableObject {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

@main
struct OWAWidgetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // Using property-initializer syntax so SwiftUI evaluates each expression exactly once,
    // regardless of how many times the App struct is re-instantiated during startup.
    // With the old pattern (_foo = StateObject(wrappedValue: Foo()) inside an explicit init()),
    // SwiftUI can call init() multiple times, each creating a live CalendarService + background
    // tasks — causing duplicate reminder panels.
    @StateObject private var localizationService = LocalizationService(resourceBundle: .main)
    @StateObject private var calendarService = CalendarService()
    @StateObject private var updateCheckService = UpdateCheckService()
    @StateObject private var appearanceService = AppearanceService()
    @StateObject private var colleaguePresenceService = ColleaguePresenceService()
    /// Held, not observed: nothing in `body` reads mail, and observing it re-ran `body` for every
    /// change in the service, which rebuilt the popover and the menu bar label each time (twice
    /// per swipe in the inbox panel). The views that show mail observe the service themselves.
    @StateObject private var mailHolder = UnobservedObject(MailService())
    private var mailService: MailService { mailHolder.value }

    // Static: one delegate instance survives across App struct re-evaluations.
    private static let notificationDelegate = AppNotificationDelegate()

    init() {
        DiagnosticLog.event("App init")
        PerfProbe.startWatchingMainRunLoop()
        UNUserNotificationCenter.current().delegate = Self.notificationDelegate
        configureAppIcon()
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(mail: mailService)
                .presentationShield()
                .environmentObject(calendarService)
                .environmentObject(mailService)
                .environmentObject(localizationService)
                .environmentObject(updateCheckService)
                .environmentObject(appearanceService)
                .environmentObject(colleaguePresenceService)
                .environment(\.locale, localizationService.locale)
                .onAppear {
                    setupNotificationDelegate()
                    syncLocalization()
                    colleaguePresenceService.attach(calendarService)
                    mailService.attach(calendarService)
                    mailService.localization = localizationService
                }
                .onChange(of: localizationService.selectedLanguage) { _ in
                    syncLocalization()
                }
        } label: {
            MenuBarLabelView()
                .environmentObject(colleaguePresenceService)
                .environmentObject(calendarService)
                .environmentObject(mailService)
                .environmentObject(localizationService)
                .environment(\.locale, localizationService.locale)
                .onAppear {
                    syncLocalization()
                    updateCheckService.start()
                    appearanceService.applyOnLaunch()
                    setupGlobalHotkeyJoin()
                    // The menu-bar label renders at launch, ahead of the popover: wiring here
                    // means the colleagues section is ready the first time the popover opens.
                    colleaguePresenceService.attach(calendarService)
                    mailService.attach(calendarService)
                    mailService.localization = localizationService
                }
        }
        .menuBarExtraStyle(.window)

        Window(localizationService.tr("mail.window.title"), id: "mail") {
            MailAccountWindow(service: mailService)
                .presentationShield()
                .environmentObject(localizationService)
                .environmentObject(calendarService)
                .environmentObject(appearanceService)
                .environmentObject(colleaguePresenceService)
                .environment(\.locale, localizationService.locale)
                .onAppear {
                    DiagnosticLog.event("Window mail appeared")
                    AppDelegate.mailWindowVisible = true
                    AppDelegate.updateActivationPolicy()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    AppDelegate.mailWindowVisible = false
                    AppDelegate.updateActivationPolicy()
                }
        }
        .defaultSize(width: 1180, height: 760)
        .defaultPosition(.center)

        Window(localizationService.tr("mail.compose.window.title"), id: "mail-compose") {
            MailComposeWindowContent(service: mailService)
                .presentationShield()
                .environmentObject(localizationService)
                .environmentObject(appearanceService)
                .environment(\.locale, localizationService.locale)
                .onAppear {
                    DiagnosticLog.event("Window mail-compose appeared")
                    AppDelegate.mailComposeWindowVisible = true
                    AppDelegate.updateActivationPolicy()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    AppDelegate.mailComposeWindowVisible = false
                    AppDelegate.updateActivationPolicy()
                }
        }
        .defaultSize(width: 640, height: 560)
        .defaultPosition(.center)

        Window(localizationService.tr("window.create.meeting.title"), id: "create-meeting") {
            CreateMeetingWindowContent(calendarService: calendarService)
                .presentationShield()
                .environmentObject(localizationService)
                .environmentObject(appearanceService)
                .environment(\.locale, localizationService.locale)
                .onAppear {
                    DiagnosticLog.event("Window create-meeting appeared")
                    AppDelegate.createMeetingWindowVisible = true
                    AppDelegate.updateActivationPolicy()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    AppDelegate.createMeetingWindowVisible = false
                    AppDelegate.updateActivationPolicy()
                }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 900, height: 680)
        .defaultPosition(.center)

        Window(localizationService.tr("window.settings.title"), id: "settings") {
            SettingsView(calendarService: calendarService)
                .presentationShield()
                .environmentObject(localizationService)
                .environmentObject(mailService)
                .environmentObject(updateCheckService)
                .environmentObject(appearanceService)
                .environment(\.locale, localizationService.locale)
                // The sidebar needs the room: a window remembered at the old 600 pt grows to fit.
                .frame(minWidth: 680, minHeight: 600)
                .onAppear {
                    DiagnosticLog.event("Window settings appeared")
                    syncLocalization()
                    updateCheckService.start()
                    AppDelegate.settingsWindowVisible = true
                    AppDelegate.updateActivationPolicy()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    AppDelegate.settingsWindowVisible = false
                    AppDelegate.updateActivationPolicy()
                }
                .onChange(of: localizationService.selectedLanguage) { _ in
                    syncLocalization()
                }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

    }

    /// Wires the notification delegate to the live CalendarService owned by SwiftUI.
    /// Called from onAppear so it runs after @StateObject is fully initialised.
    private func setupNotificationDelegate() {
        Self.notificationDelegate.onJoinFromNotification = { [calendarService] item in
            calendarService.openJoinURL(for: item)
            PostJoinDismissController.shared.dismissAfterJoin(context: .notificationAction)
        }
        Self.notificationDelegate.onOpenMail = { [mailService] conversationID in
            NSApp.activate(ignoringOtherApps: true)
            // The label opens the window on `openRequest`; without an id, open the inbox.
            mailService.open(conversationID: conversationID ?? "")
        }
        Self.notificationDelegate.resolveReminderItems = { [calendarService] ids in
            let byID = Dictionary(calendarService.events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return ids.compactMap { byID[$0] }.map(MeetingReminderItem.init(event:))
        }
    }

    private func syncLocalization() {
        calendarService.setNotificationLocalization(localizationService.notificationLocalization)
        calendarService.setInvitationLocalization(localizationService.invitationLocalization)
    }

    private func setupGlobalHotkeyJoin() {
        GlobalHotkeyJoinService.shared.start(calendarService: calendarService)
        // Same launch-time hook: the label renders at launch, so MCP clients can connect before
        // the popover has ever been opened.
        MCPServerService.shared.start(calendarService: calendarService, mailService: mailService)
        // `owawidget://` links: the label is now on screen to open the mail window, and the MCP
        // tools are there to turn their short mail ids back into Exchange ids.
        AppURLRouter.shared.attach(mailService: mailService) { MCPServerService.shared.resolveMailID($0) }
    }

    private func configureAppIcon() {
        if let icon = NSImage(named: "AppIcon") ?? NSImage(named: "AppIcon.icns") {
            NSApplication.shared.applicationIconImage = icon
        }
    }
}

// MARK: - App delegate

/// Brings the create-meeting window to the front when the app is activated via Cmd+Tab.
/// Needed because dynamic setActivationPolicy(.regular) from LSUIElement doesn't
/// automatically raise windows on activation.
///
/// IMPORTANT: this must NOT touch any other window (e.g. the settings window).
/// applicationDidBecomeActive fires during SwiftUI's window-construction phase when a
/// new Window scene mounts; calling makeKeyAndOrderFront on a half-constructed window
/// reliably crashes on macOS Sequoia (15.x). The settings window also flips the app to
/// `.regular` while it's open (so it shows in the Dock and is reachable via Cmd+Tab), but
/// it does NOT need an explicit raise: a regular app's main window is brought forward by
/// the system on activation. So we scope this raise strictly to create-meeting via a flag
/// set in its onAppear/onDisappear plus an identifier check as a belt-and-suspenders guard,
/// which also keeps us off the half-constructed settings window during its mount.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `owawidget://` links come as a Get URL Apple Event. Taken here, before launch finishes, so
    /// a link that launches the app is not lost, and so SwiftUI does not answer it by opening a
    /// window of its own.
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Copies of attachments a previous run left behind.
        MailAttachmentFiles.sweepPreviews()
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string) else { return }
        MainActor.assumeIsolated { AppURLRouter.shared.handle(url) }
    }

    /// Flipped to `true` while the create-meeting window is on screen.
    /// Mutated from SwiftUI onAppear/onDisappear (main thread). Read from
    /// applicationDidBecomeActive (main thread). Single-thread access only.
    nonisolated(unsafe) static var createMeetingWindowVisible = false

    /// Flipped to `true` while the settings window is on screen.
    /// Same single-thread (main) access contract as `createMeetingWindowVisible`.
    nonisolated(unsafe) static var settingsWindowVisible = false

    /// The mail window and the compose window; same single-thread contract as above.
    nonisolated(unsafe) static var mailWindowVisible = false
    nonisolated(unsafe) static var mailComposeWindowVisible = false

    /// Shows the app in the Dock (`.regular`) while any normal window is on screen,
    /// and hides it back to a pure menu-bar agent (`.accessory`) once they all close.
    /// Computed from the union of window-visibility flags so closing one window while
    /// another stays open doesn't prematurely drop the Dock icon.
    @MainActor
    static func updateActivationPolicy() {
        let shouldShowInDock = createMeetingWindowVisible || settingsWindowVisible || mailWindowVisible || mailComposeWindowVisible
        let becomesRegular = shouldShowInDock && NSApp.activationPolicy() != .regular
        NSApp.setActivationPolicy(shouldShowInDock ? .regular : .accessory)
        if becomesRegular, NSApp.isActive { reactivateAsRegular() }
    }

    /// The window was opened from the menu bar, so the app was activated while still an agent;
    /// activating it again now that it is regular changes nothing. ⌘Tab orders apps by their
    /// last activation and puts one that has none at the end. Handing activation to the Dock
    /// (never in ⌘Tab) and taking it back gives it a real one: first in the list, as any app
    /// that just opened a window.
    @MainActor
    private static func reactivateAsRegular() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        // After the window's own `NSApp.activate` in `onAppear`, which would otherwise undo this.
        DispatchQueue.main.async {
            dock.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        let createMeetingVisible = AppDelegate.createMeetingWindowVisible
        DiagnosticLog.event(
            "AppDelegate.applicationDidBecomeActive createMeetingVisible=\(createMeetingVisible)"
        )
        guard createMeetingVisible else { return }
        NSApp.windows
            .filter {
                AppDelegate.shouldRaiseWindow(
                    createMeetingVisible: createMeetingVisible,
                    identifier: $0.identifier?.rawValue,
                    canBecomeMain: $0.canBecomeMain,
                    isPanel: $0 is NSPanel,
                    isVisible: $0.isVisible
                )
            }
            .forEach { $0.makeKeyAndOrderFront(nil) }
    }

    /// Pure predicate deciding whether a given AppKit window should be raised on
    /// `applicationDidBecomeActive`. Extracted from the inline filter so the branching
    /// can be unit-tested without instantiating real `NSWindow` objects.
    ///
    /// The rules, in order:
    ///   1. If the create-meeting window is not currently on screen — never raise anything.
    ///      Settings and any other window stay where they are.
    ///   2. The candidate window must be a normal main window (not a panel, popover or
    ///      utility window) and currently visible. Raising a half-constructed or hidden
    ///      window is what crashed v1.0.37 on Sequoia.
    ///   3. The candidate window must be the create-meeting window specifically,
    ///      identified by `Window(id:)` matching `"create-meeting"`. We match by
    ///      `contains` because SwiftUI may decorate the raw identifier with suffixes
    ///      (e.g. `"create-meeting-AppWindow-1"`) and the exact format isn't a stable
    ///      contract across macOS versions.
    static func shouldRaiseWindow(
        createMeetingVisible: Bool,
        identifier: String?,
        canBecomeMain: Bool,
        isPanel: Bool,
        isVisible: Bool
    ) -> Bool {
        guard createMeetingVisible else { return false }
        guard canBecomeMain, !isPanel, isVisible else { return false }
        guard let identifier, identifier.contains("create-meeting") else { return false }
        return true
    }
}

// MARK: - Notification delegate

enum NotificationJoinAction: Equatable {
    case join(MeetingReminderItem)
    case choose([MeetingReminderItem])
    case open(URL)
    case unresolved
}

final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    var onJoinFromNotification: ((MeetingReminderItem) -> Void)?
    /// Opens the mail window, at a conversation when the notification names one.
    var onOpenMail: ((String?) -> Void)?
    /// Turns the event identifiers carried in `userInfo` back into reminder items, reading from
    /// the encrypted event cache. Always invoked on the main queue.
    var resolveReminderItems: (([String]) -> [MeetingReminderItem])?

    // Called when user taps a notification or its action button
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        // "New MCP client" carries no meeting; there is nothing to join.
        guard !response.notification.request.identifier.hasPrefix(MCPServerService.notificationIdentifierPrefix) else { return }
        // A new-mail notification opens its conversation in the mail window.
        if response.notification.request.identifier.hasPrefix(MailService.notificationIdentifierPrefix) {
            let conversationID = response.notification.request.content.userInfo["conversationID"] as? String
            DispatchQueue.main.async { self.onOpenMail?(conversationID) }
            return
        }
        let handled = removeDeliveredForJoinAction(
            actionIdentifier: response.actionIdentifier,
            requestIdentifier: response.notification.request.identifier,
            removeDelivered: { ids in
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        )
        guard handled else { return }

        let userInfo = response.notification.request.content.userInfo
        let eventIDs = Self.decodeEventIDs(from: userInfo)
        let legacyItems = Self.decodeItems(from: userInfo)
        let carriedURL = (userInfo["joinURL"] as? String).flatMap(URL.init(string:))

        // One path for every payload shape. Notifications now carry identifiers rather than the
        // meetings themselves, so resolution can come up empty — an unreadable event cache, or a
        // meeting deleted server-side since the reminder was scheduled. That must not dead-end:
        // fall back to whatever the notification carried, and failing that leave a trace, because
        // a Join click that does nothing at all is indistinguishable from a broken app.
        DispatchQueue.main.async {
            let resolved = eventIDs.flatMap { self.resolveReminderItems?($0) } ?? []

            switch Self.joinAction(resolved: resolved, legacy: legacyItems, carriedURL: carriedURL) {
            case .join(let item):
                self.onJoinFromNotification?(item)
            case .choose(let items):
                MeetingJoinSelectionController.shared.present(items: items) { selected in
                    self.onJoinFromNotification?(selected)
                }
            case .open(let url):
                guard MeetingURLOpener.open(url) else { return }
                PostJoinDismissController.shared.dismissAfterJoin(context: .notificationAction)
            case .unresolved:
                DiagnosticLog.event(
                    "Notification join unresolved ids=\(eventIDs?.count ?? 0) legacy=\(legacyItems?.count ?? 0) hasURL=\(carriedURL != nil)"
                )
            }
        }
    }

    /// What a Join click should do, given what could be recovered from the notification.
    ///
    /// Split out from the handler so the fallback order is testable: identifiers resolved against
    /// the cache win, then the payload embedded by a pre-update build, then any URL the
    /// notification itself carried. `unresolved` is a real outcome, not an impossible one — the
    /// cache can be empty or undecryptable — and it must stay visible in the diagnostics rather
    /// than turning into a click that does nothing.
    static func joinAction(
        resolved: [MeetingReminderItem],
        legacy: [MeetingReminderItem]?,
        carriedURL: URL?
    ) -> NotificationJoinAction {
        let items = resolved.isEmpty ? (legacy ?? []) : resolved
        if items.count == 1, let item = items.first { return .join(item) }
        if items.count > 1 { return .choose(items) }
        if let carriedURL { return .open(carriedURL) }
        return .unresolved
    }

    // Show banner even when app is frontmost
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(PresentationPrivacy.current().permitsNotifications ? [.banner, .sound] : [])
    }

    static func decodeEventIDs(from userInfo: [AnyHashable: Any]) -> [String]? {
        guard let raw = userInfo[NotificationService.eventIDsUserInfoKey] as? String,
              let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([String].self, from: data)
    }

    static func decodeItems(from userInfo: [AnyHashable: Any]) -> [MeetingReminderItem]? {
        guard let raw = userInfo[NotificationService.itemsUserInfoKey] as? String,
              let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([MeetingReminderItem].self, from: data)
    }

    @discardableResult
    func removeDeliveredForJoinAction(
        actionIdentifier: String,
        requestIdentifier: String,
        removeDelivered: ([String]) -> Void
    ) -> Bool {
        guard actionIdentifier == NotificationService.actionID ||
              actionIdentifier == UNNotificationDefaultActionIdentifier
        else { return false }

        // Ensure the clicked notification is removed from Notification Center.
        // Without this, macOS may keep the delivered banner visible after Join.
        removeDelivered([requestIdentifier])

        return true
    }
}
