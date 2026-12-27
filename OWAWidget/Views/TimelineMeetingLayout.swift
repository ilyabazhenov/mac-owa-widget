import Foundation

struct HourSlotMeetingItem: Identifiable, Sendable, Hashable {
    var id: String { event.id }

    let event: CalendarEvent
    let laneIndex: Int
    let laneCount: Int
}

struct DayHourSlot: Identifiable, Sendable, Hashable {
    let startDate: Date
    let endDate: Date
    let items: [HourSlotMeetingItem]

    var id: String { Self.id(startingAt: startDate) }

    /// The slot's identity, which is also what the timeline scrolls to. One value for both on
    /// purpose: newer macOS (seen on 27) resolves `ScrollViewProxy.scrollTo` against the
    /// `ForEach(slots)` element identity, and a different `.id(_:)` on the row is never found —
    /// the list then silently stays at midnight. Older versions go by the row's `.id(_:)`.
    static func id(startingAt startDate: Date) -> String {
        "\(startDate.timeIntervalSince1970)"
    }
}

struct TimelineBlockMetrics: Sendable, Hashable {
    let topOffset: Double
    let height: Double
}

struct TimelineCardFrame: Sendable, Hashable {
    let xOffset: Double
    let yOffset: Double
    let width: Double
    let height: Double

    var centerX: Double { xOffset + width / 2 }
    var centerY: Double { yOffset + height / 2 }
}

enum TimelineFocus: String, CaseIterable, Sendable {
    case currentHour, currentHalfHour, nextMeeting, twoHoursEarlier

    static let key = "timelineOpeningFocus"
    static let defaultMode: Self = .currentHour

    var localizationKey: String { "timeline.focus." + rawValue }
}

/// One automatic correction after cached events are replaced. Live scrolling
/// always hands control to the user, including during delayed layout retries.
struct TimelineOpening: Equatable {
    private(set) var generation = 0
    private(set) var awaitsRefresh = false

    mutating func begin(_ mode: TimelineFocus, isToday: Bool = true) {
        generation += 1
        // On other days even clock-based modes can reveal an offscreen meeting.
        awaitsRefresh = mode == .nextMeeting || !isToday
    }

    mutating func userScrolled() {
        generation += 1
        awaitsRefresh = false
    }

    mutating func refreshed(isSyncing: Bool) -> Bool {
        guard awaitsRefresh, !isSyncing else { return false }
        awaitsRefresh = false
        generation += 1
        return true
    }
}

enum TimelineMeetingLayout {
    private static let slotDurationMinutes = 30

    static func makeHourSlots(
        events: [CalendarEvent],
        sectionDate: Date,
        calendar: Calendar = .current,
        startHour: Int = 0,
        endHour: Int = 24,
        referenceDate: Date? = nil
    ) -> [DayHourSlot] {
        let dayStart = calendar.startOfDay(for: sectionDate)
        let slotBounds = adjustedHourBounds(
            sectionDate: sectionDate,
            calendar: calendar,
            startHour: startHour,
            endHour: endHour,
            referenceDate: referenceDate
        )
        let sortedEvents = events.sorted {
            if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
            if $0.endDate != $1.endDate { return $0.endDate < $1.endDate }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        let laneMetadataByID = makeLaneMetadata(events: sortedEvents)

        guard
            let sectionStart = calendar.date(byAdding: .hour, value: slotBounds.start, to: dayStart),
            // The final hour of a 25-hour day must have a target for late meetings.
            let sectionEnd = slotBounds.end == 24
                ? calendar.date(byAdding: .day, value: 1, to: dayStart)
                : calendar.date(byAdding: .hour, value: slotBounds.end, to: dayStart),
            sectionStart < sectionEnd
        else {
            return []
        }

        var slotsByIndex: [(index: Int, start: Date, end: Date)] = []
        var slotStart = sectionStart
        var slotIndex = 0
        while slotStart < sectionEnd {
            guard let slotEnd = calendar.date(byAdding: .minute, value: slotDurationMinutes, to: slotStart) else {
                break
            }
            slotsByIndex.append((index: slotIndex, start: slotStart, end: slotEnd))
            slotStart = slotEnd
            slotIndex += 1
        }

        var itemsBySlot: [Int: [HourSlotMeetingItem]] = Dictionary(
            uniqueKeysWithValues: slotsByIndex.map { ($0.index, []) }
        )

        for event in sortedEvents {
            guard let targetSlot = slotsByIndex.first(where: { slot in
                event.startDate < slot.end && event.endDate > slot.start
            }) else {
                continue
            }
            let laneMetadata = laneMetadataByID[event.id] ?? (laneIndex: 0, laneCount: 1)
            itemsBySlot[targetSlot.index, default: []].append(
                HourSlotMeetingItem(
                    event: event,
                    laneIndex: laneMetadata.laneIndex,
                    laneCount: laneMetadata.laneCount
                )
            )
        }

        return slotsByIndex.map { slot in
            DayHourSlot(
                startDate: slot.start,
                endDate: slot.end,
                items: itemsBySlot[slot.index] ?? []
            )
        }
    }

    /// Organizer line on timeline cards: hidden in multi-lane compact layout except for non-first lanes when the meeting is at least one hour.
    static func showsTimelineOrganizer(laneIndex: Int, laneCount: Int, eventDuration: TimeInterval) -> Bool {
        let safeLaneCount = max(1, laneCount)
        if safeLaneCount <= 1 { return true }
        return laneIndex > 0 && eventDuration >= 3600
    }

    static func blockMetrics(
        for event: CalendarEvent,
        gridStart: Date,
        pointsPerMinute: Double,
        verticalGap: Double,
        minimumHeight: Double = 38,
        maximumHeight: Double = 96
    ) -> TimelineBlockMetrics {
        let minutesFromStart = max(0, event.startDate.timeIntervalSince(gridStart) / 60)
        let topOffset = minutesFromStart * pointsPerMinute
        let durationHeight = max(0, event.duration / 60 * pointsPerMinute)

        return TimelineBlockMetrics(
            topOffset: topOffset,
            height: durationHeight
        )
    }

    static func cardFrame(
        for event: CalendarEvent,
        laneIndex: Int,
        laneCount: Int,
        gridStart: Date,
        leftInset: Double,
        cardAreaWidth: Double,
        laneSpacing: Double,
        pointsPerMinute: Double,
        verticalGap: Double
    ) -> TimelineCardFrame {
        let safeLaneCount = max(1, laneCount)
        let safeLaneIndex = min(max(0, laneIndex), safeLaneCount - 1)
        let safeLaneSpacing = max(0, laneSpacing)
        let availableWidth = max(0, cardAreaWidth)
        let cardWidth = max(
            0,
            (availableWidth - Double(safeLaneCount - 1) * safeLaneSpacing) / Double(safeLaneCount)
        )
        let xOffset = leftInset + Double(safeLaneIndex) * (cardWidth + safeLaneSpacing)
        let metrics = blockMetrics(
            for: event,
            gridStart: gridStart,
            pointsPerMinute: pointsPerMinute,
            verticalGap: verticalGap
        )

        return TimelineCardFrame(
            xOffset: xOffset,
            yOffset: metrics.topOffset,
            width: cardWidth,
            height: metrics.height
        )
    }

    /// Snap to a real row of the selected day. On a repeated hour the two rows have
    /// different absolute dates, even though their local clock labels are identical.
    static func scrollAnchorSlotStart(
        sectionDate: Date,
        now: Date,
        calendar: Calendar,
        events: [CalendarEvent] = [],
        visibleMinutes: Int? = nil,
        mode: TimelineFocus = .defaultMode
    ) -> Date? {
        guard let day = calendar.dateInterval(of: .day, for: sectionDate) else { return nil }
        let today = calendar.isDate(sectionDate, inSameDayAs: now)
        let clock: Date
        if today {
            clock = now
        } else {
            clock = calendar.date(bySettingHour: calendar.component(.hour, from: now),
                                  minute: calendar.component(.minute, from: now), second: 0,
                                  of: day.start, matchingPolicy: .nextTime) ?? day.start
        }
        let elapsed = max(0, Int(clock.timeIntervalSince(day.start) / 60))
        var minutes: Int
        switch mode {
        case .currentHour:
            // Find the first real row of this local hour. A spring transition
            // can skip only the first 30 minutes. On a repeated hour the second
            // occurrence must keep its own absolute row.
            let nominal = elapsed - calendar.component(.minute, from: clock)
            let start = day.start.addingTimeInterval(Double(nominal) * 60)
            let sameHour = calendar.component(.hour, from: start) == calendar.component(.hour, from: clock)
            let zone = calendar.timeZone
            let sameOffset = zone.secondsFromGMT(for: start) == zone.secondsFromGMT(for: clock)
            minutes = sameHour && sameOffset ? nominal : elapsed
        case .currentHalfHour:
            minutes = elapsed
        case .nextMeeting:
            // A meeting in progress stays in view, even if it began yesterday.
            // On a different day start with that day's first valid meeting.
            let lower = today ? now : day.start
            let candidate = events.lazy.filter {
                MeetingConflicts.occupiesTime($0) && $0.startDate < day.end && $0.endDate > lower
            }.map { max(lower, $0.startDate) }.min()
            minutes = candidate.map { Int($0.timeIntervalSince(day.start) / 60) } ?? elapsed
        case .twoHoursEarlier:
            minutes = max(0, elapsed - 120)
        }
        // Paging to an empty-looking evening must not hide an entire day's
        // meetings. Keep the chosen clock position whenever a meeting fits.
        let row = max(0, minutes) / slotDurationMinutes * slotDurationMinutes
        if mode != .nextMeeting, !today, let visibleMinutes, visibleMinutes > 0,
           let first = firstMeetingMinutes(
               events: events, dayStart: day.start, calendar: calendar,
               ifNoneOverlaps: row..<(row + max(slotDurationMinutes, visibleMinutes - slotDurationMinutes))
           ) {
            minutes = max(0, first - slotDurationMinutes)
        }
        let lastMinute = max(0, Int(day.duration / 60) - 1)
        let snapped = min(lastMinute, max(0, minutes)) / slotDurationMinutes * slotDurationMinutes
        return calendar.date(byAdding: .minute, value: snapped, to: day.start)
    }

    /// Minutes from the day's start to its earliest meeting, or `nil` when the day has none or
    /// one of them shows in `window`. Counts meetings with a time that start on this day and are
    /// not cancelled — the ones the grid draws as cards worth scrolling to.
    private static func firstMeetingMinutes(
        events: [CalendarEvent],
        dayStart: Date,
        calendar: Calendar,
        ifNoneOverlaps window: Range<Int>
    ) -> Int? {
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return nil }
        let spans = events
            .filter { !$0.isAllDay && !$0.isEffectivelyCancelled && $0.startDate >= dayStart && $0.startDate < dayEnd }
            .map { event in
                let start = Int(event.startDate.timeIntervalSince(dayStart) / 60)
                return start..<max(start + 1, Int(event.endDate.timeIntervalSince(dayStart) / 60))
            }
        guard !spans.contains(where: { $0.overlaps(window) }) else { return nil }
        return spans.map(\.lowerBound).min()
    }

    private static func adjustedHourBounds(
        sectionDate: Date,
        calendar: Calendar,
        startHour: Int,
        endHour: Int,
        referenceDate: Date?
    ) -> (start: Int, end: Int) {
        guard
            let referenceDate,
            calendar.isDate(referenceDate, inSameDayAs: sectionDate)
        else {
            return (startHour, endHour)
        }

        let currentHour = calendar.component(.hour, from: referenceDate)
        let safeStart = max(0, min(23, startHour))
        let safeEnd = max(safeStart + 1, min(24, endHour))
        let adjustedStart = min(safeStart, currentHour)
        let adjustedEnd = max(safeEnd, currentHour + 1)
        return (adjustedStart, adjustedEnd)
    }

    static func makeOverlapClusters(
        items: [HourSlotMeetingItem]
    ) -> [[HourSlotMeetingItem]] {
        guard !items.isEmpty else { return [] }

        let sortedItems = items.sorted {
            if $0.event.startDate != $1.event.startDate { return $0.event.startDate < $1.event.startDate }
            if $0.event.endDate != $1.event.endDate { return $0.event.endDate < $1.event.endDate }
            return $0.event.title.localizedCaseInsensitiveCompare($1.event.title) == .orderedAscending
        }

        var clusters: [[HourSlotMeetingItem]] = []
        var currentCluster: [HourSlotMeetingItem] = []
        var currentClusterMaxEnd: Date?

        for item in sortedItems {
            guard let clusterEnd = currentClusterMaxEnd else {
                currentCluster = [item]
                currentClusterMaxEnd = item.event.endDate
                continue
            }

            if item.event.startDate < clusterEnd {
                currentCluster.append(item)
                if item.event.endDate > clusterEnd {
                    currentClusterMaxEnd = item.event.endDate
                }
            } else {
                clusters.append(currentCluster)
                currentCluster = [item]
                currentClusterMaxEnd = item.event.endDate
            }
        }

        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        return clusters
    }

    private static func makeLaneMetadata(
        events: [CalendarEvent]
    ) -> [String: (laneIndex: Int, laneCount: Int)] {
        guard !events.isEmpty else { return [:] }

        let clusters = makeEventClusters(events: events)
        var metadata: [String: (laneIndex: Int, laneCount: Int)] = [:]

        for cluster in clusters {
            let laneAssignments = assignLanes(for: cluster)
            let laneCount = max(1, laneAssignments.values.max().map { $0 + 1 } ?? 1)

            for event in cluster {
                let laneIndex = laneAssignments[event.id] ?? 0
                metadata[event.id] = (laneIndex: laneIndex, laneCount: laneCount)
            }
        }

        return metadata
    }

    private static func makeEventClusters(events: [CalendarEvent]) -> [[CalendarEvent]] {
        guard !events.isEmpty else { return [] }

        var clusters: [[CalendarEvent]] = []
        var currentCluster: [CalendarEvent] = []
        var currentClusterMaxEnd: Date?

        for event in events {
            guard let clusterEnd = currentClusterMaxEnd else {
                currentCluster = [event]
                currentClusterMaxEnd = event.endDate
                continue
            }

            if event.startDate < clusterEnd {
                currentCluster.append(event)
                if event.endDate > clusterEnd {
                    currentClusterMaxEnd = event.endDate
                }
            } else {
                clusters.append(currentCluster)
                currentCluster = [event]
                currentClusterMaxEnd = event.endDate
            }
        }

        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        return clusters
    }

    private static func assignLanes(for events: [CalendarEvent]) -> [String: Int] {
        var laneEndDates: [Date] = []
        var assignments: [String: Int] = [:]

        for event in events {
            if let laneIndex = laneEndDates.firstIndex(where: { $0 <= event.startDate }) {
                laneEndDates[laneIndex] = event.endDate
                assignments[event.id] = laneIndex
            } else {
                laneEndDates.append(event.endDate)
                assignments[event.id] = laneEndDates.count - 1
            }
        }

        return assignments
    }
}
