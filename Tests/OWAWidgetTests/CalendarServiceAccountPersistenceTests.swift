import CryptoKit
import XCTest
@testable import OWAWidget

/// Behaviour when the encrypted account store cannot be written — the master key lives in the
/// Keychain and the user can decline access to it, so this is a reachable state rather than a
/// theoretical one. The in-memory account list must never claim something the disk does not.
///
/// Accounts are seeded through the cleartext legacy key, which also exercises the
/// `.fallBackToLegacy` policy: with the key unavailable the encrypted read fails, the cleartext
/// copy is preserved, and the service still comes up with its accounts.
@MainActor
final class CalendarServiceAccountPersistenceTests: XCTestCase {
    private var directory: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    private let legacyAccountsKey = "calendarAccounts"

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("account-persistence-tests-\(UUID().uuidString)", isDirectory: true)
        suiteName = "account.persistence.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        if let directory { try? FileManager.default.removeItem(at: directory) }
        try super.tearDownWithError()
    }

    private func makeAccount() -> CalendarAccount {
        CalendarAccount(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            displayName: "Работа",
            serverURL: "https://mail.example.com",
            email: "user@example.com"
        )
    }

    private func makeService(keyAvailable: Bool, cache: any EventCacheStoring = EmptyEventCacheStore()) -> CalendarService {
        let secureStore = SecureStore(
            directory: directory,
            keyProvider: keyAvailable
                ? InMemorySecureStoreKeyProvider(key: key)
                : UnavailableSecureStoreKeyProvider()
        )
        return CalendarService(
            providers: [],
            eventCacheStore: cache,
            accountStore: CalendarService.makeAccountStore(secureStore: secureStore, defaults: defaults),
            notificationService: SilentNotificationService(),
            customMeetingReminders: SilentMeetingReminderController(),
            loadPersistedAccounts: true,
            startBackgroundTasks: false,
            forgetPassword: { [forgotten] id in forgotten.append(id) }
        )
    }

    private let forgotten = ForgottenPasswords()
    /// One key for the seeded container and the service, so a service with the key can read it.
    private let key = SymmetricKey(size: .bits256)

    private func seedLegacyAccount() throws {
        defaults.set(try JSONEncoder().encode([makeAccount()]), forKey: legacyAccountsKey)
    }

    private func seedEncryptedAccount() {
        let writable = SecureStore(directory: directory, keyProvider: InMemorySecureStoreKeyProvider(key: key))
        let store = CalendarService.makeAccountStore(secureStore: writable, defaults: defaults)
        XCTAssertTrue(store.save([makeAccount()]))
    }

    // MARK: - Distinguishing "no accounts" from "cannot read accounts"

    // The popover shows an invitation to add an account when `accounts` is empty. If it did that
    // for a store it merely failed to read, the obvious next step — adding the account again —
    // would persist a one-element list over the accounts still on disk. So the two states have to
    // stay distinguishable at the service level.

    func testCachedMeetingsRequireAnAccessibleMatchingAccountAfterRestart() {
        let local = SecureStore(directory: directory, keyProvider: InMemorySecureStoreKeyProvider(key: key))
        let cache = EventCacheStore(secureStore: local, userDefaults: defaults, legacyKey: nil)
        let now = Date()
        func meeting(_ name: String, _ id: UUID) -> CalendarEvent {
            CalendarEvent(id: name, title: name, startDate: now, endDate: now + 600,
                          location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                          isAllDay: false, organizer: nil, accountID: id)
        }
        let removedID = UUID()
        cache.save(events: [meeting("active", makeAccount().id), meeting("removed", removedID)],
                   rangeStart: now, rangeEnd: now + 86400)
        let savedAt = cache.load()?.savedAt
        let empty = makeService(keyAvailable: true, cache: cache)
        XCTAssertTrue(empty.events.isEmpty)
        XCTAssertNil(empty.eventCoverage)
        seedEncryptedAccount()
        let locked = makeService(keyAvailable: false, cache: cache)
        XCTAssertTrue(locked.events.isEmpty)
        XCTAssertEqual(cache.load()?.events.count, 2)
        let restored = makeService(keyAvailable: true, cache: cache)
        XCTAssertEqual(restored.events.map(\.id), ["active"])
        restored.discardCalendarData(for: removedID)
        XCTAssertEqual(cache.load()?.events.map(\.id), ["active"])
        XCTAssertEqual(cache.load()?.savedAt, savedAt)
    }

    func testAccountStoreUnreadableIsFalseOnCleanInstall() {
        let service = makeService(keyAvailable: true)

        XCTAssertTrue(service.accounts.isEmpty)
        XCTAssertFalse(service.accountStoreUnreadable, "чистая установка — не ошибка чтения")
    }

    func testAccountStoreUnreadableIsTrueWhenContainerCannotBeRead() {
        seedEncryptedAccount()

        let service = makeService(keyAvailable: false)

        XCTAssertTrue(service.accounts.isEmpty, "прочитать нечем")
        XCTAssertTrue(
            service.accountStoreUnreadable,
            "аккаунты на диске есть — UI не должен предлагать завести их заново"
        )
    }

    func testAccountStoreUnreadableIsFalseWhenLegacyCopyRescuesAccounts() throws {
        seedEncryptedAccount()
        try seedLegacyAccount()

        let service = makeService(keyAvailable: false)

        XCTAssertEqual(service.accounts.map(\.email), ["user@example.com"])
        XCTAssertFalse(service.accountStoreUnreadable, "аккаунты доехали — предупреждать не о чем")
    }

    // MARK: - Reading

    func testAccountsStillLoadFromLegacyCopyWhenKeyIsUnavailable() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: false)

        XCTAssertEqual(service.accounts.map(\.email), ["user@example.com"])
        XCTAssertNotNil(
            defaults.data(forKey: legacyAccountsKey),
            "открытую копию нельзя удалять, пока зашифрованная не записана"
        )
    }

    // MARK: - Legacy accounts do not get the saved password

    // The password is found by account id, and the id is readable from the Keychain item without
    // a prompt. A process that deletes `accounts.enc` and writes the old cleartext key with that
    // id and its own server would otherwise receive the domain password on the next sync.

    func testAccountsMigratedFromLegacyKeyLoseSavedPassword() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: true)

        XCTAssertEqual(service.accounts.map(\.email), ["user@example.com"])
        XCTAssertNil(defaults.data(forKey: legacyAccountsKey), "миграция прошла")
        XCTAssertEqual(forgotten.ids, [makeAccount().id])
    }

    func testAccountsRescuedByLegacyCopyLoseSavedPassword() throws {
        seedEncryptedAccount()
        try seedLegacyAccount()
        _ = makeService(keyAvailable: false)

        XCTAssertEqual(forgotten.ids, [makeAccount().id])
    }

    func testAccountsFromEncryptedStoreKeepSavedPassword() {
        seedEncryptedAccount()
        let service = makeService(keyAvailable: true)

        XCTAssertEqual(service.accounts.count, 1)
        XCTAssertTrue(forgotten.ids.isEmpty)
    }

    func testAccountWithoutPasswordIsNotTouchedWhenMigrated() throws {
        var account = makeAccount()
        account.accountType = .eventKit
        defaults.set(try JSONEncoder().encode([account]), forKey: legacyAccountsKey)
        _ = makeService(keyAvailable: true)

        XCTAssertTrue(forgotten.ids.isEmpty)
    }

    // MARK: - Writing

    func testUpdateAccountRollsBackWhenPersistenceFails() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: false)

        var updated = try XCTUnwrap(service.accounts.first)
        updated.displayName = "Переименованный"

        XCTAssertThrowsError(try service.updateAccount(updated, newPassword: nil)) { error in
            XCTAssertEqual(error as? CalendarServiceError, .accountPersistenceFailed)
        }
        XCTAssertEqual(
            service.accounts.first?.displayName,
            "Работа",
            "при неудачной записи список должен вернуться к прежнему состоянию"
        )
    }

    func testUpdateAccountKeepsChangeWhenPersistenceSucceeds() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: true)

        var updated = try XCTUnwrap(service.accounts.first)
        updated.displayName = "Переименованный"

        XCTAssertNoThrow(try service.updateAccount(updated, newPassword: nil))
        XCTAssertEqual(service.accounts.first?.displayName, "Переименованный")
    }

    // MARK: - The stored password stays with its server

    func testChangingServerWithoutPasswordIsRefused() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: true)

        var updated = try XCTUnwrap(service.accounts.first)
        updated.serverURL = "https://attacker.example.net"

        XCTAssertThrowsError(try service.updateAccount(updated, newPassword: nil)) { error in
            XCTAssertEqual(error as? CalendarServiceError, .passwordRequiredForNewServer)
        }
        XCTAssertEqual(service.accounts.first?.serverURL, "https://mail.example.com")
    }

    func testChangingLoginWithoutPasswordIsRefused() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: true)

        var updated = try XCTUnwrap(service.accounts.first)
        updated.email = "someone.else@example.com"

        XCTAssertThrowsError(try service.updateAccount(updated, newPassword: nil)) { error in
            XCTAssertEqual(error as? CalendarServiceError, .passwordRequiredForNewServer)
        }
    }

    // MARK: - The Keychain secret names its server

    // The account store can be forged by any process of the user; the binding inside the Keychain
    // secret cannot. A password goes only to the server and login it was typed for.

    func testBoundPasswordIsUsedForItsOwnServer() {
        let account = makeAccount()
        let binding = CalendarService.credentialBinding(of: account)
        XCTAssertEqual(binding, "mail.example.com:443|user@example.com")
        XCTAssertEqual(CalendarService.use(of: StoredPassword(password: "p", binding: binding), for: account), .use("p"))

        var sameServer = account
        sameServer.serverURL = "MAIL.example.com./owa"
        sameServer.email = " User@Example.com "
        XCTAssertEqual(CalendarService.use(of: StoredPassword(password: "p", binding: binding), for: sameServer), .use("p"))
    }

    func testBoundPasswordIsRefusedForAnotherServerPortOrLogin() {
        let original = makeAccount()
        let stored = StoredPassword(password: "p", binding: CalendarService.credentialBinding(of: original))

        var otherServer = original
        otherServer.serverURL = "https://attacker.example.net"
        XCTAssertEqual(CalendarService.use(of: stored, for: otherServer), .refuse)

        var otherPort = original
        otherPort.serverURL = "https://mail.example.com:4443"
        XCTAssertEqual(CalendarService.use(of: stored, for: otherPort), .refuse)

        var otherLogin = original
        otherLogin.email = "someone@example.com"
        XCTAssertEqual(CalendarService.use(of: stored, for: otherLogin), .refuse)
    }

    func testUnboundPasswordIsBoundToTheAccountOnFirstUse() {
        let account = makeAccount()
        XCTAssertEqual(
            CalendarService.use(of: StoredPassword(password: "p", binding: nil), for: account),
            .useAndBind("p", binding: "mail.example.com:443|user@example.com")
        )
    }

    func testAccountWithoutServerIsNotBound() {
        var account = makeAccount()
        account.accountType = .googleCalendar
        XCTAssertNil(CalendarService.credentialBinding(of: account))
        XCTAssertEqual(CalendarService.use(of: StoredPassword(password: "p", binding: nil), for: account), .use("p"))
    }

    func testStoredPasswordAppliesWhileServerAndLoginStayTheSame() {
        let original = makeAccount()
        var sameServer = original
        sameServer.serverURL = "MAIL.example.com./owa"
        sameServer.email = " User@Example.com "
        sameServer.displayName = "Другое имя"
        XCTAssertTrue(CalendarService.storedPasswordStillApplies(from: original, to: sameServer))

        var otherServer = original
        otherServer.serverURL = "https://mail.example.com.attacker.net"
        XCTAssertFalse(CalendarService.storedPasswordStillApplies(from: original, to: otherServer))

        var otherPort = original
        otherPort.serverURL = "https://mail.example.com:4443/owa"
        XCTAssertFalse(CalendarService.storedPasswordStillApplies(from: original, to: otherPort))

        var explicitDefaultPort = original
        explicitDefaultPort.serverURL = "https://mail.example.com:443"
        XCTAssertTrue(CalendarService.storedPasswordStillApplies(from: original, to: explicitDefaultPort))

        var unparseable = original
        unparseable.serverURL = "http://mail.example.com"
        XCTAssertFalse(CalendarService.storedPasswordStillApplies(from: original, to: unparseable))
    }

    func testRemoveAccountReportsPersistenceFailure() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: false)
        let account = try XCTUnwrap(service.accounts.first)

        // Deleting a Keychain password that was never created succeeds, so this stays off the
        // real login keychain.
        XCTAssertThrowsError(try service.removeAccount(account)) { error in
            XCTAssertEqual(error as? CalendarServiceError, .accountPersistenceFailed)
        }
    }

    func testSuccessfulUpdateDrainsTheCleartextCopy() throws {
        try seedLegacyAccount()
        let service = makeService(keyAvailable: true)

        var updated = try XCTUnwrap(service.accounts.first)
        updated.displayName = "Переименованный"
        XCTAssertNoThrow(try service.updateAccount(updated, newPassword: nil))

        XCTAssertNil(defaults.data(forKey: legacyAccountsKey), "открытая копия пережила успешную запись")
    }
}

// MARK: - Doubles

/// Shared across the CalendarService suites; not file-private for that reason.
final class EmptyEventCacheStore: EventCacheStoring {
    func load() -> EventCacheSnapshot? { nil }
    func save(_ snapshot: EventCacheSnapshot) {}
    func clear() {}
}

actor SilentNotificationService: NotificationServicing {
    func setup(localization: NotificationLocalization) {}
    func requestAuthorization() async {}
    func removeAllPendingMeetingNotifications() async {}
    func scheduleNotifications(for events: [CalendarEvent], leadMinutes: Int, localization: NotificationLocalization) async {}
}

@MainActor
final class SilentMeetingReminderController: CustomMeetingReminderControlling {
    func discardReminders(for accountID: UUID) {}
    func cancelAll(closeActiveReminder: Bool) {}
    func reschedule(
        events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization,
        sound: MeetingReminderSound
    ) {}
}


private final class ForgottenPasswords: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [UUID] = []

    var ids: [UUID] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ id: UUID) {
        lock.lock()
        stored.append(id)
        lock.unlock()
    }
}
