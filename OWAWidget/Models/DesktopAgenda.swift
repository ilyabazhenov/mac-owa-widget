import Foundation

/// Only interface preferences go to UserDefaults. Keep at least one section visible.
struct DesktopSections: OptionSet, Sendable {
    let rawValue: Int
    static let key = "desktopAgendaSections"
    static let meetings = Self(rawValue: 1)
    static let availability = Self(rawValue: 2)
    static let mail = Self(rawValue: 4)
    static let all: Self = [.meetings, .availability, .mail]

    static func restored(_ value: Int) -> Self {
        let sections = Self(rawValue: value)
        return sections.isEmpty || !sections.isSubset(of: .all) ? .all : sections
    }

    func setting(_ section: Self, enabled: Bool) -> Self {
        let result = enabled ? union(section) : subtracting(section)
        return result.isEmpty ? self : result
    }

    var height: CGFloat {
        68 + (contains(.availability) ? 34 : 0) + (contains(.meetings) ? 64 : 0) + (contains(.mail) ? 30 : 0)
    }
}

/// A snapshot for the display day. Never infer availability from an incomplete sync.
struct DesktopAgenda {
    enum Status: Equatable {
        case unknown, clear, freeUntil(Date), busyUntil(Date)
    }

    let status: Status?
    let coversToday: Bool
    let meetings: [CalendarEvent]
    let unread: Int?

    init(events: [CalendarEvent], now: Date, calendar: Calendar, coverage: DateInterval?,
         mailEnabled: Bool, inboxUnread: Int?, sections: DesktopSections = .all) {
        unread = sections.contains(.mail) && mailEnabled ? inboxUnread : nil
        let today = calendar.dateInterval(of: .day, for: now)
        if let today, let coverage {
            coversToday = coverage.start <= now && coverage.end >= today.end
        } else {
            coversToday = false
        }
        guard sections != .mail else {
            meetings = []
            status = nil
            return
        }
        guard let day = today else {
            meetings = []
            status = sections.contains(.availability) ? .unknown : nil
            return
        }
        let remaining = MeetingConflicts.conflicts(
            with: DateInterval(start: now, end: day.end), excluding: nil, in: events
        )
        // Keep today's occupancy independent from the next event after a quiet evening.
        if !sections.contains(.meetings) {
            meetings = []
        } else if remaining.isEmpty, coversToday, let coverage, coverage.end > day.end {
            let later = events.lazy.filter {
                $0.startDate >= day.end && $0.startDate < coverage.end && MeetingConflicts.occupiesTime($0)
            }.min { ($0.startDate, $0.endDate, $0.id) < ($1.startDate, $1.endDate, $1.id) }
            meetings = later.map { [$0] } ?? []
        } else {
            meetings = Array(remaining.prefix(2))
        }
        guard sections.contains(.availability) else {
            status = nil
            return
        }
        guard coversToday else {
            status = .unknown
            return
        }
        guard let first = remaining.first else {
            status = .clear
            return
        }
        guard first.startDate <= now else {
            status = .freeUntil(first.startDate)
            return
        }
        // An overlapping or back-to-back meeting extends the busy period.
        var end = first.endDate
        for event in remaining.dropFirst() {
            if event.startDate > end { break }
            end = max(end, event.endDate)
        }
        // Today's rows stop at midnight. A continuous busy interval can
        // extend into subsequent days covered by the same sync.
        if end >= day.end, let coverage, coverage.end > day.end {
            let later = events.filter {
                $0.startDate >= day.end && $0.startDate < coverage.end && MeetingConflicts.occupiesTime($0)
            }.sorted { $0.startDate < $1.startDate }
            for event in later {
                if event.startDate > end { break }
                end = max(end, event.endDate)
            }
        }
        status = .busyUntil(end)
    }
}
