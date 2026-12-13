import CryptoKit
import Foundation

struct TimeBudget {
    let minutes: Int
    let inProgress: [Item]
    let nextEvent: Item?
    let suggestions: [Item]

    init(items: [Item], requested: Int, now: Date, finishedEvents: Set<UUID> = [], calendar: Calendar = .current) {
        let events = items.filter {
            $0.kind == .event && !$0.deleted && $0.availableDuringEvent != true
                && $0.date != nil && ($0.end ?? .distantPast) > now
        }
        inProgress = events.filter { $0.date! <= now && !finishedEvents.contains($0.id) }
        let next = events.filter { $0.date! > now }.min { $0.date! < $1.date! }
        nextEvent = next
        let untilNext = next?.date.map { Int($0.timeIntervalSince(now) / 60) } ?? requested
        let limit = inProgress.isEmpty ? max(0, min(requested, untilNext)) : 0
        minutes = limit
        let tomorrow = calendar.dateInterval(of: .day, for: now)!.end
        func rank(_ task: Item) -> (Int, Int, Int, Date, String, String) {
            let due = task.date ?? .distantFuture
            return (due < tomorrow ? 0 : 1, task.state == .active ? 0 : 1,
                    task.priority > 0 ? task.priority : 10, due, task.title, task.id.uuidString)
        }
        let eligible = items.filter { task in
            guard task.kind == .task, !task.deleted, !task.completed, task.state != .waiting,
                  let estimate = task.estimatedMinutes else { return false }
            return estimate > 0 && estimate <= limit
        }
        suggestions = Array(eligible.sorted { rank($0) < rank($1) }.prefix(3))
    }
}

extension Planner {
    func addMenuTask(_ input: String, now: Date = .now) throws -> String {
        try quickTask(input, now: now, inbox: false).title
    }

    func addInboxTask(_ input: String, now: Date = .now) throws -> String {
        try quickTask(input, now: now, inbox: true).title
    }

    func addBacklogTask(_ input: String, folder: String = "", lane: PlanningLane = .backlog) throws -> String {
        try captureBoardTask(input, folder: folder, lane: lane).title
    }

    func captureBoardTask(_ input: String, folder: String, lane: PlanningLane, minutes: Int? = nil, notes: String = "", due: Date? = nil, allDay: Bool = true, clearDue: Bool = false, repeatRule: RepeatRule = .none) throws -> Item {
        let now = Date.now
        let placement: BoardPlacement? = lane == .week ? .week(Item.dayKey(PlanningLane.weekStart(now))) : lane == .backlog ? .backlog : nil
        return try quickTask(input, now: now, inbox: lane == .backlog, placement: placement, folder: folder, boardLane: lane, minutes: minutes, notes: notes, due: due, allDay: allDay, clearDue: clearDue, repeatRule: repeatRule)

    }

    private func quickTask(_ input: String, now: Date, inbox: Bool, placement: BoardPlacement? = nil, folder: String = "", boardLane: PlanningLane? = nil, minutes: Int? = nil, notes: String = "", due: Date? = nil, allDay: Bool = true, clearDue: Bool = false, repeatRule: RepeatRule = .none) throws -> Item {
        var title = input
        var estimate: Int?
        if boardLane != nil,
           let match = input.wholeMatch(of: #/(?i)(.+?)\s+(?:(\d{1,3})\s*(?:hours?|hrs?|h))?\s*(?:(\d{1,3})\s*(?:minutes?|mins?|m))?\s*/#),
           match.2 != nil || match.3 != nil {
            let minutes = (match.2.flatMap { Int($0) } ?? 0) * 60 + (match.3.flatMap { Int($0) } ?? 0)
            if minutes > 0 { estimate = minutes; title = String(match.1) }
        }
        let parsed = CaptureParser.parse(title, now: now)
        guard !parsed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PlannerError.message("Enter a task name.") }
        let date = due ?? (clearDue ? nil : parsed.date) ?? ((inbox || boardLane != nil) && repeatRule == .none ? nil : now)
        let timed = due != nil ? !allDay : parsed.hasTime
        var task = Item(kind: .task, title: parsed.title, date: date.map { timed ? $0 : Calendar.current.startOfDay(for: $0) }, allDay: date != nil && !timed, tags: parsed.tags)
        if inbox { task.inboxOverride = true }
        task.repeatRule = repeatRule
        task.body = notes
        task.estimatedMinutes = minutes ?? estimate
        task.boardPlacement = placement
        if boardLane == .today { task.plannedDay = Item.dayKey(now) }
        task.folder = folder
        let isShared = sharedLists.contains { $0.name == folder }
        let target = isShared ? nil : captureListID ?? destinations[.reminders]
        guard save(task, original: nil, destination: target, selectSaved: false) else {
            let issue = message ?? "The task could not be saved."
            message = nil
            throw PlannerError.message(issue)
        }
        guard let saved = storedRecord(id: task.id) else { throw PlannerError.message("The saved task could not be loaded.") }
        return saved
    }

    func setEstimate(_ minutes: Int?, for id: UUID) throws {
        guard var task = active.first(where: { $0.id == id && $0.kind == .task }), let workspace else {
            throw PlannerError.message("This task is no longer available.")
        }
        if let minutes, minutes <= 0 { throw PlannerError.message("Enter a positive estimate in minutes.") }
        task.estimatedMinutes = minutes
        try workspace.write(task)
        outboundHooks.enqueue(.updated, item: task, workspace: workspacePath)
        reloadDisk()
    }

    func resumeDraft(for folder: String) -> Item {
        // The same implicit folder can acquire its first note on two different Macs.
        let key = "lifeos.folder.resume/" + folder.precomposedStringWithCanonicalMapping
        let hash = SHA256.hash(data: Data(key.utf8))
        let id = Data(hash.prefix(16)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        if let stored = storedRecord(id: id) { return stored }
        return Item(id: id, kind: .note, title: folder, folder: folder, groupType: "Project next step")
    }

    func saveResume(_ original: Item, text: String, links: [UUID], addresses: String) throws {
        guard let workspace else { throw PlannerError.message("Choose a workspace first.") }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var urls: [URL] = []
        for entry in addresses.split(whereSeparator: \.isNewline) {
            let raw = entry.trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { continue }
            guard let url = URL(string: raw), ["https","http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false else { throw PlannerError.message("Enter a full web address on each line.") }
            if !urls.contains(url) { urls.append(url) }
        }
        guard !line.isEmpty || (urls.isEmpty && links.isEmpty) else {
            throw PlannerError.message("Add a next step for these links.")
        }
        var record = original
        record.body = line
        record.links = links
        record.referenceURLs = urls
        record.deleted = line.isEmpty
        try workspace.write(record)
        reloadDisk()
    }
}
