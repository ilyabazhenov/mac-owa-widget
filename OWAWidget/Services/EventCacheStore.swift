import Foundation

protocol EventCacheStoring {
    func load() -> EventCacheSnapshot?
    func save(_ snapshot: EventCacheSnapshot)
    func clear()
}

extension EventCacheStoring {
    func save(events: [CalendarEvent], rangeStart: Date, rangeEnd: Date) {
        save(EventCacheSnapshot(version: EventCacheSnapshot.currentVersion, savedAt: Date(),
                                rangeStart: rangeStart, rangeEnd: rangeEnd, events: events))
    }

    // Local edits preserve the time of the last successful sync.
    func removeEvents(for accountID: UUID) {
        guard let snapshot = load() else { return }
        let kept = snapshot.events.filter { $0.accountID != accountID }
        if kept.count != snapshot.events.count {
            save(EventCacheSnapshot(version: snapshot.version, savedAt: snapshot.savedAt,
                                    rangeStart: snapshot.rangeStart, rangeEnd: snapshot.rangeEnd, events: kept))
        }
    }
}

struct EventCacheSnapshot: Codable, Sendable, Equatable {
    static let currentVersion = 1
    let version: Int
    let savedAt: Date
    let rangeStart: Date
    let rangeEnd: Date
    let events: [CalendarEvent]
}

/// Offline snapshot of the calendar, encrypted at rest.
///
/// This is the most sensitive thing the app persists — meeting titles, locations, attendee
/// addresses, full agendas and join URLs that frequently embed conference secrets — so it moved
/// out of the cleartext preferences plist into ``SecureStore``. The failure policy is
/// `.treatAsEmpty`: an unreadable container costs a cold start with no cache and nothing more,
/// because the next sync rebuilds it from the server.
struct EventCacheStore: EventCacheStoring {
    static let storageName = "events"
    static let legacyDefaultsKey = "cachedCalendarEventsV1"

    private let backing: SecureCodableStore<EventCacheSnapshot>

    init(
        secureStore: SecureStore = .shared,
        userDefaults: UserDefaults = .standard,
        name: String = EventCacheStore.storageName,
        legacyKey: String? = EventCacheStore.legacyDefaultsKey
    ) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        self.backing = SecureCodableStore(
            name: name,
            legacyKey: legacyKey,
            store: secureStore,
            defaults: userDefaults,
            policy: .treatAsEmpty,
            encoder: encoder,
            decoder: decoder
        )
    }

    func load() -> EventCacheSnapshot? {
        guard let snapshot = backing.load() else { return nil }
        guard snapshot.version == EventCacheSnapshot.currentVersion else { return nil }
        return snapshot
    }

    func save(_ snapshot: EventCacheSnapshot) { backing.save(snapshot) }

    func clear() {
        backing.clear()
    }
}
