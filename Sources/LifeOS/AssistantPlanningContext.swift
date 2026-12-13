import Foundation

/// The same local-day rules as the agenda, with the clock and calendar injected for testing.
struct AssistantPlanningContext {
    struct Occurrence: Encodable {
        var localStart: String
        var completed: Bool
    }

    struct Record: Encodable {
        let id: UUID
        let kind: String
        let title: String
        var due: String?
        var start: String?
        var end: String?
        var allDay: Bool?
        var plannedDay: String?
        var recurrence: String?
        var occurrences: [Occurrence]?
        var completed: Bool?
        var status: String?
        var estimateMinutes: Int?
        var subtasks: [Subtask]?
        var notes: String?
        var readOnly: Bool?
    }

    struct Snapshot: Encodable {
        let scope: String
        var list: String?
        var listInstructions: String?
        let localNow: String
        let timeZone: String
        let firstDay: String?
        let lastDay: String?
        let matchingRecords: Int
        let omittedRecords: Int
        let records: [Record]
    }

    let snapshot: Snapshot
    let scopeKey: String
    let json: String

    init(items: [Item], selection: Item?, scope: String, now: Date = .now, calendar: Calendar = .current,
         byteBudget: Int = 28_000, list: String? = nil, listInstructions: String? = nil) throws {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        let start = calendar.startOfDay(for: now)
        let days: [Date]
        switch scope {
        case "Today": days = [start]
        case "Week": days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        default: days = []
        }
        let matches: [Item]
        switch scope {
        case "Today", "Week":
            matches = items.filter { item in !item.deleted && days.contains { item.isOnAgenda(on: $0, calendar: calendar) } }
        case "Overdue":
            matches = items.filter { $0.kind == .task && !$0.deleted && !$0.completed && ($0.date ?? .distantFuture) < start }
        case "Current list":
            guard let list else { throw PlannerError.message("Open a list to use its AI context.") }
            matches = items.filter { !$0.deleted && $0.folder == list && $0.kind == .task }
        case "Selected item":
            guard let selectedID = selection?.id, let selection = items.first(where: { !$0.deleted && $0.id == selectedID }) else {
                throw PlannerError.message("Select a planner item or choose a different context.")
            }
            matches = [selection]
        default: matches = []
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var records: [Record] = []
        var remaining = byteBudget
        for item in matches.prefix(scope == "Week" ? 60 : 45) {
            func timestamp(_ date: Date) -> String {
                item.allDay ? Item.dayKey(date, calendar: calendar) : formatter.string(from: date)
            }
            var record = Record(id: item.id, kind: item.kind.rawValue, title: String(item.title.prefix(300)))
            if item.readOnly { record.readOnly = true }
            record.allDay = item.date == nil ? nil : item.allDay
            if item.kind == .task {
                record.due = item.date.map(timestamp)
                record.plannedDay = item.plannedDay
                record.completed = item.completed
                record.status = item.completed ? "Completed" : item.state.rawValue
                record.estimateMinutes = item.estimatedMinutes
                if !item.subtasks.isEmpty, scope == "Selected item" {
                    record.subtasks = item.subtasks.prefix(30).map { subtask in
                        var brief = subtask
                        brief.title = String(subtask.title.prefix(140))
                        return brief
                    }
                }
            } else {
                record.start = item.date.map(timestamp)
                record.end = item.end.map(timestamp)
            }
            if item.kind == .habit, let anchor = item.date {
                // Legacy habits without an explicit rule recur daily in Item.happens(on:).
                record.recurrence = item.repeatRule == .none ? "daily" : item.repeatRule.rawValue
                let hour = calendar.component(.hour, from: anchor)
                let minute = calendar.component(.minute, from: anchor)
                record.occurrences = days.compactMap { day in
                    guard item.happens(on: day, calendar: calendar),
                          let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { return nil }
                    let key = Item.dayKey(day, calendar: calendar)
                    return Occurrence(localStart: item.allDay ? key : formatter.string(from: time),
                                      completed: item.habitDays.contains(key))
                }
            } else if item.repeatRule != .none {
                record.recurrence = item.repeatRule.rawValue
            }
            if !item.body.isEmpty { record.notes = String(item.body.prefix(scope == "Selected item" ? 1600 : 350)) }
            var size = try encoder.encode(record).count
            while size > remaining, record.subtasks?.isEmpty == false {
                record.subtasks?.removeLast()
                size = try encoder.encode(record).count
            }
            guard size <= remaining else { continue }
            remaining -= size
            records.append(record)
        }
        let first = days.first.map { Item.dayKey($0, calendar: calendar) }
        let last = days.last.map { Item.dayKey($0, calendar: calendar) }
        snapshot = Snapshot(scope: scope, list: scope == "Current list" ? list : nil,
                            listInstructions: scope == "Current list" ? listInstructions.map { String($0.prefix(800)) } : nil, localNow: formatter.string(from: now), timeZone: calendar.timeZone.identifier,
                            firstDay: first, lastDay: last, matchingRecords: matches.count,
                            omittedRecords: matches.count - records.count, records: records)
        scopeKey = [scope, scope == "Current list" ? list ?? "" : "", scope == "Selected item" ? selection?.id.uuidString ?? "" : "",
                    scope == "None" ? "" : (first ?? Item.dayKey(start, calendar: calendar)), calendar.timeZone.identifier].joined(separator: "|")
        json = String(decoding: try encoder.encode(snapshot), as: UTF8.self)
    }
}
