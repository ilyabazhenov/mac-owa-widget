import Foundation

struct FloatingCalendarDay {
    static let offsets = -7...30
    let offset: Int
    let interval: DateInterval

    init(now: Date, offset: Int, calendar: Calendar) {
        let bounded = min(Self.offsets.upperBound, max(Self.offsets.lowerBound, offset))
        self.offset = bounded
        let date = calendar.date(byAdding: .day, value: bounded, to: now) ?? now
        interval = calendar.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 0)
    }

    var hasPrevious: Bool { offset > Self.offsets.lowerBound }
    var hasNext: Bool { offset < Self.offsets.upperBound }

    func fullyCovered(by coverage: DateInterval?) -> Bool {
        guard let coverage else { return false }
        return coverage.start <= interval.start && coverage.end >= interval.end
    }
}
