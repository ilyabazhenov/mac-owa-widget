import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case russian = "ru"

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .system: "language.option.system"
        case .english: "language.option.english"
        case .russian: "language.option.russian"
        }
    }
}

@MainActor
final class LocalizationService: ObservableObject {
    static let storageKey = "appLanguage"

    @Published var selectedLanguage: AppLanguage {
        didSet {
            userDefaults.set(selectedLanguage.rawValue, forKey: Self.storageKey)
        }
    }

    private let userDefaults: UserDefaults
    private let preferredLanguagesProvider: () -> [String]
    private let resourceBundle: Bundle
    private var dateFormatterCache: [String: DateFormatter] = [:]

    var effectiveLanguageCode: String {
        switch selectedLanguage {
        case .english:
            return AppLanguage.english.rawValue
        case .russian:
            return AppLanguage.russian.rawValue
        case .system:
            return Self.supportedLanguageCode(from: preferredLanguagesProvider())
        }
    }

    var locale: Locale {
        Locale(identifier: effectiveLanguageCode)
    }

    init(
        userDefaults: UserDefaults = .standard,
        selectedLanguage: AppLanguage? = nil,
        preferredLanguages: [String]? = nil,
        resourceBundle: Bundle? = nil
    ) {
        self.userDefaults = userDefaults
        self.preferredLanguagesProvider = { preferredLanguages ?? Locale.preferredLanguages }
        self.resourceBundle = resourceBundle ?? Self.defaultResourceBundle()

        if let selectedLanguage {
            self.selectedLanguage = selectedLanguage
        } else if
            let stored = userDefaults.string(forKey: Self.storageKey),
            let storedLanguage = AppLanguage(rawValue: stored)
        {
            self.selectedLanguage = storedLanguage
        } else {
            self.selectedLanguage = .system
        }
    }

    func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = localizedString(forKey: key)
        guard !args.isEmpty else { return format }
        return String(format: format, locale: locale, arguments: args)
    }

    func minutes(_ count: Int) -> String {
        plural(key: "unit.minutes", count: count)
    }

    func minutesShort(_ count: Int) -> String {
        plural(key: "unit.minutes.short", count: count)
    }

    func hoursShort(_ count: Int) -> String {
        plural(key: "unit.hours.short", count: count)
    }

    func daysShort(_ count: Int) -> String {
        plural(key: "unit.days.short", count: count)
    }

    /// Компактная длительность для countdown-строк: «45 мин», «3 ч 20 мин», «2 д 5 ч».
    /// Многодневная встреча (отпуск, командировка) иначе печаталась бы как «2 464 мин».
    func compactDuration(minutes: Int) -> String {
        switch CompactDuration.breakdown(minutes: minutes) {
        case .minutes(let value):
            return minutesShort(value)
        case .hoursMinutes(let hours, let restMinutes):
            guard restMinutes > 0 else { return hoursShort(hours) }
            return "\(hoursShort(hours)) \(minutesShort(restMinutes))"
        case .daysHours(let days, let restHours):
            guard restHours > 0 else { return daysShort(days) }
            return "\(daysShort(days)) \(hoursShort(restHours))"
        }
    }

    /// Unit marks and words of the menu bar label ("12 мин", "Через 7 мин").
    var menuBarUnits: MenuBarUnits {
        MenuBarUnits(
            minutes: tr("menubar.unit.minutes"),
            hours: tr("menubar.unit.hours"),
            days: tr("menubar.unit.days"),
            nowRemaining: tr("menubar.status.now.remaining"),
            nowOverlap: tr("menubar.status.now.overlap"),
            nextIn: tr("menubar.status.next.in"),
            free: tr("menubar.status.free"),
            freeFor: tr("menubar.status.free.for")
        )
    }

    func meetings(_ count: Int) -> String {
        plural(key: "unit.meetings", count: count)
    }

    func days(_ count: Int) -> String {
        plural(key: "unit.days", count: count)
    }

    var notificationLocalization: NotificationLocalization {
        NotificationLocalization(
            localeIdentifier: effectiveLanguageCode,
            joinActionTitle: tr("notification.action.join"),
            dismissActionTitle: tr("notification.action.dismiss"),
            bodyWithJoinFormat: tr("notification.body.with.join"),
            bodyWithoutJoinFormat: tr("notification.body.without.join"),
            clusterTitleFormat: tr("notification.title.cluster")
        )
    }

    var invitationLocalization: MeetingInvitationLocalization {
        var strings = MeetingInvitationLocalization(
            localeIdentifier: effectiveLanguageCode,
            titleSingle: tr("invitations.panel.title.single"),
            titleMultipleFormat: tr("invitations.panel.title.multiple"),
            titleUpdates: tr("invitations.panel.title.updates"),
            kindInvited: tr("invitations.kind.invited"),
            kindRescheduled: tr("invitations.kind.rescheduled"),
            kindCancelled: tr("invitations.kind.cancelled"),
            organizerFormat: tr("invitations.organizer"),
            previousTimeFormat: tr("invitations.previous.time"),
            seriesFormat: tr("invitations.series"),
            allDay: tr("invitations.all.day"),
            today: tr("date.today"),
            tomorrow: tr("date.tomorrow"),
            acceptTitle: tr("meeting.rsvp.accept"),
            tentativeTitle: tr("meeting.rsvp.tentative"),
            declineTitle: tr("meeting.rsvp.decline"),
            openTitle: tr("invitations.action.open"),
            hideTitle: tr("invitations.action.hide"),
            closeTitle: tr("notification.action.dismiss"),
            sendFailed: tr("meeting.rsvp.error.send.failed"),
            moreFormat: tr("invitations.more"),
            notifyOnHelp: tr("invitations.notify.on.help"),
            notifyOffHelp: tr("invitations.notify.off.help"),
            seriesAllFormat: tr("invitations.series.all"),
            seriesAllSilentFormat: tr("invitations.series.all.silent"),
            doneAccept: tr("meeting.reply.done.accept"),
            doneTentative: tr("meeting.reply.done.tentative"),
            doneDecline: tr("meeting.reply.done.decline"),
            doneSeries: tr("meeting.reply.done.series"),
            doneSent: tr("meeting.reply.done.sent"),
            doneSilent: tr("meeting.reply.done.silent")
        )
        strings.conflictFree = tr("invitations.conflict.free")
        strings.conflictSeriesFreeFormat = tr("invitations.conflict.series.free")
        strings.conflictSingleFormat = tr("invitations.conflict.single")
        strings.conflictTentativeFormat = tr("invitations.conflict.tentative")
        strings.conflictMultipleFormat = tr("invitations.conflict.multiple")
        strings.conflictMoreFormat = tr("invitations.conflict.more")
        strings.conflictSeriesFormat = tr("invitations.conflict.series")
        strings.deleteTitle = tr("meeting.cancelled.delete")
        strings.deletingTitle = tr("meeting.cancelled.deleting")
        strings.retryTitle = tr("meeting.cancelled.retry")
        strings.deletedText = tr("meeting.cancelled.deleted")
        strings.deletedPartFormat = tr("meeting.cancelled.deleted.part")
        strings.deleteFailedFormat = tr("meeting.cancelled.delete.failed")
        return strings
    }

    func syncStatusText(_ status: SyncStatus, relativeTo now: Date = Date()) -> String {
        switch status {
        case .idle:
            return tr("sync.status.idle")
        case .syncing:
            return tr("sync.status.syncing")
        case .lastSynced(let date):
            return tr("sync.status.synced", relativeSyncPhrase(since: date, now: now))
        case .offlineCached(let message):
            return tr("sync.status.offline.cached", message)
        case .error(let message):
            return tr("sync.status.error", message)
        case .authenticationRequired:
            return tr("sync.status.auth.required")
        case .certificateTrustRequired:
            return tr("sync.status.certificate.untrusted")
        case .loginHostApprovalRequired:
            return tr("sync.status.login.host.approval")
        }
    }

    /// The status in a line that already offers its fix: "Invalid password" next to a Settings
    /// button rather than "Invalid password — update in Settings", which the button repeats and
    /// which did not fit beside it. Other statuses read as in `syncStatusText`.
    func compactSyncStatusText(_ status: SyncStatus, relativeTo now: Date = Date()) -> String {
        switch status {
        case .authenticationRequired: tr("sync.status.auth.required.short")
        case .certificateTrustRequired: tr("sync.status.certificate.untrusted.short")
        case .loginHostApprovalRequired: tr("sync.status.login.host.approval.short")
        default: syncStatusText(status, relativeTo: now)
        }
    }

    func daySectionLabel(for date: Date, calendar: Calendar = AppTimeZone.calendar, relativeTo referenceNow: Date = Date()) -> String {
        if calendar.isDate(date, inSameDayAs: referenceNow) {
            return "\(tr("date.today")), \(dayAndMonthLabel(for: date, calendar: calendar))"
        }
        let startOfReference = calendar.startOfDay(for: referenceNow)
        if let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: startOfReference),
           calendar.isDate(date, inSameDayAs: tomorrowStart) {
            return tr("date.tomorrow")
        }

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = AppTimeZone.zone
        return formatter.string(from: date)
    }

    /// Formats `date` with a fixed `dateFormat` pattern (e.g. `EEE`, `EEEE, d MMMM`) using the
    /// app's selected language, so weekday and month names follow the in-app language instead of
    /// the system one. The display timezone is re-applied on every call because it can change at runtime.
    func formatDate(_ date: Date, format: String) -> String {
        let key = "\(effectiveLanguageCode)|\(format)"
        let formatter: DateFormatter
        if let cached = dateFormatterCache[key] {
            formatter = cached
        } else {
            formatter = DateFormatter()
            formatter.locale = locale
            formatter.dateFormat = format
            dateFormatterCache[key] = formatter
        }
        formatter.timeZone = AppTimeZone.zone
        return formatter.string(from: date)
    }

    /// Cached like `formatDate`: a mail list asks for it on every row it draws, and a fresh
    /// `DateFormatter` per call was most of what a row cost.
    func shortTime(_ date: Date) -> String {
        let locale = locale
        let key = "\(locale.identifier)|shortTime"
        let formatter: DateFormatter
        if let cached = dateFormatterCache[key] {
            formatter = cached
        } else {
            formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            formatter.locale = locale
            dateFormatterCache[key] = formatter
        }
        formatter.timeZone = AppTimeZone.zone
        return formatter.string(from: date)
    }

    /// "just now", "3 min ago", "2 h ago": shared by the sync footer and the mail panel's.
    func relativeSyncPhrase(since date: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 60 {
            return tr("sync.elapsed.justnow")
        }
        let minutes = Int(elapsed / 60)
        if minutes < 60 {
            return tr("sync.elapsed.ago", minutesShort(minutes))
        }
        let hours = Int(elapsed / 3600)
        return tr("sync.elapsed.ago", hoursShort(hours))
    }

    /// Resolves a `Localizable.stringsdict` plural entry for `count`.
    func plural(key: String, count: Int) -> String {
        let format = localizedString(forKey: key)
        return String.localizedStringWithFormat(format, count)
    }

    private func dayAndMonthLabel(for date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = AppTimeZone.zone
        formatter.setLocalizedDateFormatFromTemplate("d MMMM")
        return formatter.string(from: date)
    }

    private func localizedString(forKey key: String) -> String {
        localizedBundle.localizedString(forKey: key, value: key, table: nil)
    }

    private var localizedBundle: Bundle {
        guard
            let path = resourceBundle.path(forResource: effectiveLanguageCode, ofType: "lproj"),
            let bundle = Bundle(path: path)
        else {
            return resourceBundle
        }
        return bundle
    }

    private static func supportedLanguageCode(from preferredLanguages: [String]) -> String {
        for language in preferredLanguages {
            let code = Locale(identifier: language).language.languageCode?.identifier
                ?? language.split(separator: "-").first.map(String.init)
            if code == AppLanguage.russian.rawValue { return AppLanguage.russian.rawValue }
            if code == AppLanguage.english.rawValue { return AppLanguage.english.rawValue }
        }
        return AppLanguage.english.rawValue
    }

    private static func defaultResourceBundle() -> Bundle {
        if hasLocalizationResources(in: .main) {
            return .main
        }

        let sourceResourcesURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("OWAWidget/Resources")
        if
            FileManager.default.fileExists(atPath: sourceResourcesURL.path),
            let sourceResourcesBundle = Bundle(path: sourceResourcesURL.path)
        {
            return sourceResourcesBundle
        }

        return .main
    }

    private static func hasLocalizationResources(in bundle: Bundle) -> Bool {
        AppLanguage.allCases.contains { language in
            guard language != .system else { return false }
            return bundle.path(forResource: language.rawValue, ofType: "lproj") != nil
        }
    }
}
