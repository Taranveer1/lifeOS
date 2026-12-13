import Foundation

struct ScheduleRequest: Identifiable {
    let id = UUID()
    var taskID: UUID
    var suggestedStart: Date?
    var reviewDate: Date?
    var duration: Int?
    var issue: String?
    var blockID: UUID?
}

enum FreeTime {
    static func deadline(for task: Item, calendar: Calendar) -> Date? {
        guard let due = task.date else { return nil }
        return task.allDay ? calendar.dateInterval(of: .day, for: due)?.end : due
    }

    static func slots(on day: Date, minutes: Int, now: Date, deadline: Date?, events: [Item],
                      excluding blockID: UUID?, calendar: Calendar = .current) -> [DateInterval] {
        guard minutes > 0, let range = calendar.dateInterval(of: .day, for: day) else { return [] }
        let busy = events.compactMap { event -> DateInterval? in
            guard event.kind == .event, !event.deleted, event.id != blockID, event.availableDuringEvent != true,
                  let start = event.date, let end = event.end, end > start,
                  start < range.end, end > range.start else { return nil }
            return DateInterval(start: start, end: end)
        }
        var slots: [DateInterval] = []
        let length = Double(minutes) * 60
        let limit = min(range.end, deadline ?? range.end)
        var start = range.start
        while start.addingTimeInterval(length) <= limit {
            let end = start.addingTimeInterval(length)
            if start >= now && !busy.contains(where: { $0.start < end && start < $0.end }) {
                slots.append(DateInterval(start:start, end:end))
            }
            start = start.addingTimeInterval(15 * 60)
        }
        return slots
    }
}

extension Planner {
    func nextTaskToPlan(on day: Date) -> Item? {
        guard let interval = Calendar.current.dateInterval(of: .day, for: day) else { return nil }
        let candidates = active.filter {
            $0.kind == .task && !$0.completed && $0.state != .waiting && !$0.isOnAgenda(on: day)
                && ($0.date.map { $0 >= interval.end } ?? true)
        }
        // Recently captured work stays visible even when an older reminder is due sooner.
        return candidates.filter { interval.contains($0.created) }.max { $0.created < $1.created } ?? candidates.first
    }

    @discardableResult func beginTaskFocus(_ item: Item) -> Bool {
        guard let task = active.first(where: { $0.id == item.id }), task.kind == .task, !task.completed else { return false }
        if let session = focus.log.session, session.taskID == task.id, session.phase == .focus {
            if session.deadline == nil { focus.togglePause() }
            return true
        }
        if !task.readOnly, task.plannedDay != Item.dayKey(.now), !planForToday(task) { return false }
        if focus.log.session != nil { focus.end() }
        focus.startBoardTask(task)
        return focus.log.session?.taskID == task.id
    }

    @discardableResult func planForToday(_ task: Item, now: Date = .now) -> Bool {
        setPlannedDay(Item.dayKey(now), for: task.id)
    }

    @discardableResult func removeFromToday(_ task: Item) -> Bool {
        setPlannedDay(nil, for: task.id)
    }

    func isInInbox(_ item: Item) -> Bool {
        guard !item.deleted, !item.completed else { return false }
        if let override = item.inboxOverride { return override }
        if item.kind == .task, let captureListID, let ref = item.apple { return ref.calendarID == captureListID }
        return item.date == nil
    }

    func reviewItems(on day: Date) -> [Item] {
        guard let cutoff = Calendar.current.dateInterval(of:.day, for:day)?.end else { return [] }
        let key = Item.dayKey(day)
        let planned = Set(active.filter { $0.reviewedDay == key }.compactMap(\.workBlockFor))
        let scheduled = Set(active.filter { $0.happens(on:day) }.compactMap(\.workBlockFor))
        return active.filter { task in
            task.kind == .task && !task.completed && task.reviewedDay != key && !planned.contains(task.id)
                && ((task.date ?? .distantFuture) < cutoff || task.plannedDay == key || scheduled.contains(task.id) || isInInbox(task))
        }
    }

    func markInbox(_ id: UUID, included: Bool, reviewedOn: Date? = nil) throws {
        guard var task = active.first(where:{ $0.id == id && $0.kind == .task }), let workspace else {
            throw PlannerError.message("This task is no longer available.")
        }
        task.inboxOverride = included
        if let reviewedOn { task.reviewedDay = Item.dayKey(reviewedOn) }
        try workspace.write(task)
        reloadDisk()
    }

    func upcomingBlock(for taskID: UUID, now: Date = .now) -> Item? {
        active.first { $0.workBlockFor == taskID && ($0.end ?? .distantPast) > now }
    }

    var keyboardSchedulingTask: Item? {
        if rail == .details, showRail, let selected, selected.kind == .task && !selected.completed && !selected.deleted { return selected }
        guard rail == .queue && showRail else { return nil }
        let groups = queueGroups(on: day)
        return groups.lazy.flatMap(\.items).first { $0.id == focusedQueueTaskID } ?? groups.first?.items.first
    }

    func findTime(for task: Item, on day: Date? = nil) {
        scheduling = ScheduleRequest(taskID: task.id, suggestedStart: day, duration: bookingMinutes(for: task))
    }

    func bookingMinutes(for task: Item, block: Item? = nil) -> Int {
        let existing = block ?? upcomingBlock(for: task.id)
        if let start = existing?.date, let end = existing?.end, end > start {
            return max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
        }
        if let minutes = task.estimatedMinutes, minutes > 0 { return minutes }
        return 45
    }

    func queueGroups(on day: Date, now: Date = .now) -> [(title: String, items: [Item])] {
        let start = Calendar.current.startOfDay(for: day)
        let booked = Set(active.filter { ($0.end ?? .distantPast) > now }.compactMap(\.workBlockFor))
        let tasks = active.filter { $0.kind == .task && !$0.completed && $0.state != .waiting && !booked.contains($0.id) }
        let ordered = tasks.sorted {
            if $0.date != $1.date { return ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        let groups = Dictionary(grouping: ordered) { item in
            if let due = FreeTime.deadline(for: item, calendar: .current),
               due <= (Calendar.current.isDate(day, inSameDayAs: now) ? now : start) { return 0 }
            return item.isOnAgenda(on: day) ? 1 : 2
        }
        return ["Overdue", "On this day", "Remaining"].enumerated().compactMap { index, title in
            groups[index].map { (title, $0) }
        }
    }

    func canBook(into destination: String?) -> Bool {
        if demo && destination == nil && !fixture { return true }
        guard let destination else { return false }
        return apple.authorized(.calendar) && sources[.calendar, default: []].contains { $0.id == destination && $0.writable }
            && selectedSources[.calendar, default: []].contains(destination)
    }

    func dropOnCalendar(_ item: Item, at date: Date, month: Bool) async {
        guard item.kind == .task || item.workBlockFor != nil else {
            if !item.readOnly { reschedule(item, to: date, preserveHour: month) }
            return
        }
        guard let task = active.first(where: { $0.id == (item.workBlockFor ?? item.id) && !$0.completed }),
              item.workBlockFor == nil || !item.readOnly else { return }
        let minutes = bookingMinutes(for: task, block: item.workBlockFor == nil ? nil : item)
        var request = ScheduleRequest(taskID: task.id, suggestedStart: date, duration: minutes,
                                      blockID: item.workBlockFor == nil ? nil : item.id)
        if !month {
            do {
                try await book(request, slot: DateInterval(start: date, duration: Double(minutes) * 60), allowAfterDue: false)
                return
            } catch { request.issue = error.localizedDescription }
        }
        scheduling = request
    }

    @discardableResult func book(_ request: ScheduleRequest, slot: DateInterval, allowAfterDue: Bool, now: Date? = nil) async throws -> Item {
        // Read the chosen date again before saving, including changes made in Apple Calendar.
        refresh(focus:slot.start)
        await finishRefresh()
        guard let task = active.first(where:{ $0.id == request.taskID && $0.kind == .task && !$0.completed }) else {
            throw PlannerError.message("This task has been completed or removed.")
        }
        guard integrationErrors[AppleService.calendar.rawValue] == nil else {
            throw PlannerError.message("Calendar could not refresh. Try again before reserving time.")
        }
        let now = now ?? Date.now
        let existing: Item?
        if let id = request.blockID {
            guard let block = active.first(where: { $0.id == id && $0.workBlockFor == task.id && !$0.readOnly }) else {
                throw PlannerError.message("This work block is no longer available to move.")
            }
            existing = block
        } else { existing = upcomingBlock(for:task.id, now:now) }
        let endLimit = allowAfterDue ? nil : FreeTime.deadline(for:task, calendar:.current)
        let slots = FreeTime.slots(on:slot.start, minutes:Int(slot.duration / 60), now:now,
                                   deadline:endLimit, events:active, excluding:existing?.id)
        guard slots.contains(slot) else { throw PlannerError.message("That time is no longer available. Choose another opening.") }
        let destination = existing?.apple?.calendarID ?? destination(for:.event)
        guard canBook(into: destination) else {
            throw PlannerError.message("Choose a writable Apple calendar in Settings.")
        }
        var block = existing ?? Item(kind:.event, title:task.title)
        block.workBlockFor = task.id
        if !block.links.contains(task.id) { block.links.append(task.id) }
        if let day = request.reviewDate { block.reviewedDay = Item.dayKey(day) }
        block.date = slot.start
        block.end = slot.end
        block.allDay = false
        if save(block, original:existing, destination:destination, selectSaved: false), let saved = storedRecord(id: block.id) {
            bookingReceipt = saved
            return saved
        } else {
            let reason = message ?? "Unable to save the work block."
            message = nil
            throw PlannerError.message(reason)
        }
    }
}
