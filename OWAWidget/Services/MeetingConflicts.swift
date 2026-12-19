import Foundation

/// The user's other meetings sharing time with a meeting. One rule for every place that answers
/// "is this time free?": the invitation panel, the popover's invitations section, the mail tools
/// (`conflicts` of a meeting message), `get_changes` and `create_meeting`.
enum MeetingConflicts {
    /// Meetings sharing time with `interval` (half-open intervals: one ending at 14:00 does not
    /// meet one starting at 14:00). Left out: the meeting itself and its copies, cancelled,
    /// declined and all-day meetings, and entries of calendars the user cannot write to.
    /// Tentative and unanswered ones count: the time is taken all the same.
    static func conflicts(with interval: DateInterval, excluding event: CalendarEvent?, in events: [CalendarEvent]) -> [CalendarEvent] {
        var seen = Set<String>()
        return events
            .filter { other in
                guard occupiesTime(other) else { return false }
                if let event, isSameMeeting(event, other) { return false }
                return other.startDate < interval.end && interval.start < other.endDate
            }
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.startDate, $0.endDate, $0.title) < ($1.startDate, $1.endDate, $1.title) }
    }

    /// Whether `other` takes the user's time at all.
    static func occupiesTime(_ other: CalendarEvent) -> Bool {
        !other.isAllDay && !other.isEffectivelyCancelled && other.responseType != .declined && !other.isReadOnlyCalendar
            && other.endDate > other.startDate
    }

    /// The same meeting seen twice: by id, by iCalendar UID, or — when either has no UID (Exchange's
    /// calendar view does not send it, so a one-off meeting has none until its details load) — by
    /// the same start, end and title. The last catches one mailbox added as two accounts and the
    /// copy macOS syncs of an Exchange meeting.
    static func isSameMeeting(_ lhs: CalendarEvent, _ rhs: CalendarEvent) -> Bool {
        if lhs.id == rhs.id { return true }
        if let left = lhs.icalUID, let right = rhs.icalUID {
            if left == right { return lhs.startDate == rhs.startDate || !lhs.isRecurring || !rhs.isRecurring }
        }
        guard lhs.startDate == rhs.startDate, lhs.endDate == rhs.endDate else { return false }
        let left = MailVIP.normalized(lhs.title), right = MailVIP.normalized(rhs.title)
        return !left.isEmpty && left == right
    }
}

/// What the invitation panel says about a meeting's time.
enum MeetingConflictSummary: Equatable, Sendable {
    /// Nothing else then — said only when the calendar is known for the whole time.
    case free
    /// A series of `total` loaded occurrences, none of them clashing.
    case seriesFree(total: Int)
    /// One other meeting.
    case single(title: String, start: Date, end: Date, tentative: Bool)
    /// Several: how many and the first titles.
    case multiple(count: Int, titles: [String])
    /// A series: how many loaded occurrences clash, of how many, and the first days that do.
    case series(conflicting: Int, total: Int, days: [Date])

    var hasConflicts: Bool {
        switch self {
        case .free, .seriesFree: false
        case .single, .multiple, .series: true
        }
    }

    /// The line for the meeting `alert` stands for, or `nil` when nothing honest can be said:
    /// a cancellation, an all-day meeting, a time outside the synced calendar. "Free" needs
    /// `complete`: the last sync read every account, so a missing meeting is really missing.
    static func make(
        occurrences: [CalendarEvent],
        events: [CalendarEvent],
        coverage: DateInterval?,
        complete: Bool
    ) -> MeetingConflictSummary? {
        guard let coverage else { return nil }
        let known = occurrences.filter {
            !$0.isAllDay && !$0.isEffectivelyCancelled && $0.endDate > $0.startDate
                && coverage.start <= $0.startDate && $0.endDate <= coverage.end
        }
        guard !known.isEmpty else { return nil }
        let clashes = known.map { occurrence in
            (occurrence, MeetingConflicts.conflicts(
                with: DateInterval(start: occurrence.startDate, end: occurrence.endDate),
                excluding: occurrence,
                in: events
            ).filter { other in !occurrences.contains { MeetingConflicts.isSameMeeting($0, other) } })
        }
        if known.count > 1 {
            let clashing = clashes.filter { !$0.1.isEmpty }
            if clashing.isEmpty { return complete ? .seriesFree(total: known.count) : nil }
            return .series(conflicting: clashing.count, total: known.count, days: clashing.prefix(2).map { $0.0.startDate })
        }
        let others = clashes[0].1
        switch others.count {
        case 0:
            return complete ? .free : nil
        case 1:
            let other = others[0]
            return .single(title: other.title, start: other.startDate, end: other.endDate, tentative: other.responseType == .tentative)
        default:
            return .multiple(count: others.count, titles: others.prefix(2).map(\.title))
        }
    }
}
