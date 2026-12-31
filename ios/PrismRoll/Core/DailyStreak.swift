import Foundation

struct DailyStreak: Codable, Equatable, Sendable {
    private(set) var count = 0
    private(set) var lastDayID: String?
    private(set) var lastClaimedAt: Date?

    func currentCount(at date: Date, calendar: Calendar) -> Int {
        guard let lastDayID,
              let distance = DailyCalendar.dayDistance(from: lastDayID, to: date, calendar: calendar),
              (0...1).contains(distance) else { return 0 }
        return count
    }

    func claiming(at date: Date, calendar: Calendar) -> Self? {
        if let lastClaimedAt, date <= lastClaimedAt { return nil }
        var next = 1
        if let lastDayID {
            guard let days = DailyCalendar.dayDistance(from: lastDayID, to: date, calendar: calendar), days > 0 else { return nil }
            if days == 1 { next += min(max(0, count), Int.max - 1) }
        }
        return Self(count: next, lastDayID: DailyCalendar.dayID(for: date, calendar: calendar), lastClaimedAt: date)
    }
}
