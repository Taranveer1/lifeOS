import Foundation

func plannerDuration(minutes: Int) -> String {
    Duration.seconds(Double(minutes) * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
}

enum ItemKind: String, CaseIterable, Codable, Identifiable {
    case task, event, note, habit, collection
    static let supported: [Self] = [.task, .event, .note]
    var id: Self { self }
    var label: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .task: "checkmark.square"
        case .event: "calendar"
        case .note: "text.alignleft"
        case .habit: "flame"
        case .collection: "square.grid.2x2"
        }
    }
}

enum Layout: String, CaseIterable, Codable { case list, board, table }
enum TaskState: String, CaseIterable, Codable { case open = "Open", active = "In progress", waiting = "Waiting" }
enum RepeatRule: String, CaseIterable, Codable { case none, daily, weekly, monthly, yearly }

struct Subtask: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var done = false
}
struct Attachment: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var filename: String { id.uuidString + "-" + URL(fileURLWithPath: name).lastPathComponent }
}
struct AppleRef: Codable, Equatable {
    var identifier: String
    var external: String
    var calendarID: String
    var occurrence: Date?
}
struct Item: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: ItemKind
    var title: String
    var body = ""
    var date: Date?
    var end: Date?
    var allDay = false
    var timeZone: String?
    var completed = false
    var completedAt: Date?
    var priority = 0
    var estimatedMinutes: Int?
    var boardRank: Double?
    var referenceURLs: [URL]?
    var notificationMinutes: Int?
    var repeatRule: RepeatRule = .none
    var state: TaskState = .open
    var folder = ""
    var tags: [String] = []
    var starred = false
    var subtasks: [Subtask] = []
    var links: [UUID] = []
    var attachments: [Attachment] = []
    var isPlannerItem: Bool {
        ItemKind.supported.contains(kind) && groupType == nil && savedView == nil && meal == nil && foodEntry == nil && grocery == nil && workout == nil && nutrientGoals == nil
    }
    var habitDays: [String] = []
    var workBlockFor: UUID?
    var availableDuringEvent: Bool?
    var inboxOverride: Bool?
    var reviewedDay: String?
    var plannedDay: String?
    var boardPlacement: BoardPlacement?
    var archivedAt: Date?
    var groupType: String?
    var meetingURL: URL?
    var collectionID: UUID?
    var properties: [String:String]?
    var columns: [String]?
    var meal: SavedMeal?
    var nutrientGoals: [String: NutrientTarget]?
    var foodEntry: FoodEntry?
    var grocery: PantryBatch?
    var workout: WorkoutSession?
    var savedView: SavedView?
    var sharedRevision: SharedRevision?
    var remote: RemoteLink?
    var apple: AppleRef?
    var sourceName: String?
    var readOnly = false
    var created = Date()
    var modified = Date()
    var deleted = false
    var revision = 0

    static func dayKey(_ day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
    func happens(on day: Date, calendar: Calendar = .current) -> Bool {
        guard let date else { return false }
        if kind == .event, let end, let interval = calendar.dateInterval(of: .day, for: day) {
            return date < interval.end && end > interval.start
        }
        if kind == .habit {
            let start = calendar.startOfDay(for: date)
            let target = calendar.startOfDay(for: day)
            guard target >= start else { return false }
            switch repeatRule {
            case .weekly: return calendar.component(.weekday, from: date) == calendar.component(.weekday, from: day)
            case .monthly: return calendar.component(.day, from: date) == calendar.component(.day, from: day)
            case .yearly: return calendar.dateComponents([.month,.day], from: date) == calendar.dateComponents([.month,.day], from: day)
            default: return true
            }
        }
        return calendar.isDate(date, inSameDayAs: day)
    }
    func isDone(on day: Date, calendar: Calendar = .current) -> Bool {
        kind == .habit ? habitDays.contains(Self.dayKey(day, calendar: calendar)) : completed
    }
    func isOnAgenda(on day: Date, calendar: Calendar = .current) -> Bool {
        happens(on: day, calendar: calendar) || (kind == .task && plannedDay == Self.dayKey(day, calendar: calendar))
    }
}

struct SourceList: Identifiable, Hashable {
    var id: String
    var title: String
    var account: String
    var writable: Bool
}
struct SavedView: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var query: String
    var layout: Layout
    var origin: Page?
}

enum Page: Hashable, Codable {
    case home, lists, archive, plan, trainingNutrition, today, upcoming, calendar, notes, tasks, events, habits, inbox, favorites, trash, analytics
    case folder(String), tag(String), saved(SavedView.ID), collections, collection(UUID)
    var label: String {
        switch self {
        case .folder(let name), .tag(let name): name
        case .trainingNutrition: "Training & Nutrition"
        case .plan: "Task board"
        case .inbox: "Inbox"
        case .saved: "Saved view"
        case .collection: "Collection"
        default: String(describing: self).capitalized
        }
    }
    var symbol: String {
        switch self {
        case .trainingNutrition: "figure.run"
        case .home: "house"
        case .archive: "archivebox"
        case .plan: "rectangle.split.3x1"
        case .today: "sun.max.fill"
        case .upcoming: "calendar.badge.clock"
        case .calendar: "calendar"
        case .notes: "text.alignleft"
        case .tasks: "checkmark.square.fill"
        case .events: "list.bullet.rectangle"
        case .habits: "flame"
        case .inbox: "tray"
        case .favorites: "star"
        case .trash: "trash"
        case .analytics: "chart.bar"
        case .folder: "folder"
        case .tag: "circle.fill"
        case .saved: "rectangle.stack"
        case .lists, .collections, .collection: "square.grid.2x2"
        }
    }
}

extension Item {
    func habitStats(asOf day:Date, calendar:Calendar = .current) -> (streak:Int, monthRate:Int) {
        guard kind == .habit, let date else { return (0,0) }
        let today = calendar.startOfDay(for:day), start = calendar.startOfDay(for:date)
        guard start <= today else { return (0,0) }
        let checked = Set(habitDays)
        var cursor = today, streak = 0
        while cursor >= start {
            if happens(on:cursor,calendar:calendar) {
                if checked.contains(Self.dayKey(cursor, calendar: calendar)) { streak += 1 }
                else if cursor != today { break }
            }
            guard let previous = calendar.date(byAdding:.day,value:-1,to:cursor) else { break }
            cursor = previous
        }
        cursor = max(start,calendar.dateInterval(of:.month,for:today)!.start)
        var due = 0, done = 0
        while cursor <= today {
            if happens(on:cursor,calendar:calendar) { due += 1; if checked.contains(Self.dayKey(cursor, calendar: calendar)) { done += 1 } }
            cursor = calendar.date(byAdding:.day,value:1,to:cursor)!
        }
        return (streak,due == 0 ? 0 : Int((Double(done)/Double(due)*100).rounded()))
    }
    var tableDate: Date { date ?? .distantFuture }
    var tableKind: String { kind.label }
    var tableState: String { completed ? "Done" : state.rawValue }
}
