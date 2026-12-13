import Foundation

enum BoardPlacement: Codable, Equatable {
    case todayFirst, todayLater
    case backlog
    case week(String)
}

enum PlanningLane: String, CaseIterable {
    case backlog = "Backlog", week = "This week", today = "Today"

    static func dayKey(_ day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
    static func weekStart(_ now: Date) -> Date {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar.dateInterval(of: .weekOfYear, for: now)!.start
    }

    static func lane(plannedDay: String?, date: Date?, placement: BoardPlacement?, on day: Date) -> Self {
        let today = dayKey(day)
        let week = weekStart(day)
        if plannedDay == nil {
            switch placement {
            case .backlog: return .backlog
            case .week(let key) where key == dayKey(week): return .week
            default: break
            }
        }
        guard let target = plannedDay ?? date.map({ dayKey($0) }) else { return .backlog }
        if target <= today { return .today }
        let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: week)!
        return target < dayKey(nextWeek) ? .week : .backlog
    }
}

/// Sparse ranks let a drag update only the moved record. Unranked cards sort newest first.
enum TaskOrder {
    static func value(rank: Double?, created: Date, legacyIndex: Int? = nil) -> Double {
        if let rank, rank.isFinite { return rank }
        if let legacyIndex { return Double(legacyIndex) - 1_000_000 }
        return 1_000_000 - created.timeIntervalSinceReferenceDate / 86_400
    }

    static func before(_ target: Double, after previous: Double?) -> Double {
        guard let previous, previous < target else { return target - 1 }
        return previous / 2 + target / 2
    }
}
