import AppKit
import CryptoKit
import EventKit

enum PlannerError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}
enum AppleService: String, CaseIterable, Identifiable {
    case calendar = "Apple Calendar", reminders = "Apple Reminders"
    var id: Self { self }
    var entity: EKEntityType { self == .calendar ? .event : .reminder }
    var symbol: String { self == .calendar ? "calendar" : "checklist" }
}

@MainActor protocol AppleServing {
    func authorized(_ service: AppleService) -> Bool
    func request(_ service: AppleService) async throws -> Bool
    func lists(_ service: AppleService) -> [SourceList]
    func preferred(_ service: AppleService) -> String?
    func load(events: Set<String>, reminders: Set<String>, focus: Date) async throws -> [Item]
    func reminder(withIdentifier identifier: String) -> Item?
    func save(_ edit: Item, previous: Item?, destination: String) throws -> Item
    func remove(_ item: Item) throws
}

@MainActor final class ApplePlanner: AppleServing {
    let store = EKEventStore()
    func authorized(_ service: AppleService) -> Bool {
        EKEventStore.authorizationStatus(for: service.entity) == .fullAccess
    }
    func request(_ service: AppleService) async throws -> Bool {
        switch service {
        case .calendar: return try await store.requestFullAccessToEvents()
        case .reminders: return try await store.requestFullAccessToReminders()
        }
    }
    func lists(_ service: AppleService) -> [SourceList] {
        guard authorized(service) else { return [] }
        return store.calendars(for: service.entity).map {
            SourceList(id: $0.calendarIdentifier, title: $0.title, account: $0.source.title, writable: $0.allowsContentModifications)
        }.sorted { ($0.account, $0.title) < ($1.account, $1.title) }
    }
    func preferred(_ service: AppleService) -> String? {
        (service == .calendar ? store.defaultCalendarForNewEvents : store.defaultCalendarForNewReminders())?.calendarIdentifier
    }
    private func wrap(_ native: EKCalendarItem, occurrence: Date? = nil) -> Item {
        let external = native.calendarItemExternalIdentifier ?? native.calendarItemIdentifier
        let anchor = occurrence.map { String($0.timeIntervalSinceReferenceDate) } ?? ""
        let hash = Array(SHA256.hash(data: Data("\(external)|\(anchor)".utf8)).prefix(16))
        let id = hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        var item = Item(id: id, kind: native is EKEvent ? .event : .task, title: native.title ?? "")
        item.body = native.notes ?? ""
        if let url = native.url, ["http","https"].contains(url.scheme) { item.meetingURL = url }
        if let url = native.url, url.scheme == "lifeos", url.host == "item", occurrence == nil, let uid = UUID(uuidString:url.lastPathComponent) {
            item.id = uid
            if native is EKEvent, let task = URLComponents(url:url, resolvingAgainstBaseURL:false)?.queryItems?.first(where:{ $0.name == "task" })?.value.flatMap(UUID.init(uuidString:)) {
                item.workBlockFor = task
                item.links = [task]
            }
        }
        if item.meetingURL == nil && native is EKEvent {
            let text = [native.location,native.notes].compactMap { $0 }.joined(separator:" ")
            if let match = text.range(of:#"https://(?:[A-Za-z0-9.-]+\.)?(?:zoom\.us|meet\.google\.com|teams\.microsoft\.com|teams\.live\.com)/[^\s<>]+"#,options:.regularExpression) {
                item.meetingURL = URL(string:String(text[match]))
            }
        }
        item.sourceName = native.calendar.title
        item.readOnly = !native.calendar.allowsContentModifications
        item.apple = AppleRef(identifier: native.calendarItemIdentifier, external: external, calendarID: native.calendar.calendarIdentifier, occurrence: occurrence)
        item.timeZone = native.timeZone?.identifier
        item.created = native.creationDate ?? .distantPast
        item.modified = native.lastModifiedDate ?? item.created
        if let event = native as? EKEvent {
            item.date = event.startDate
            item.end = event.endDate
            item.allDay = event.isAllDay
            item.availableDuringEvent = event.availability == .free || event.status == .canceled
        }
        if let reminder = native as? EKReminder {
            item.completed = reminder.isCompleted
            item.completedAt = reminder.completionDate
            item.priority = reminder.priority
            if let due = reminder.dueDateComponents {
                var calendar = due.calendar ?? Calendar.current
                if let zone = due.timeZone { calendar.timeZone = zone }
                item.date = calendar.date(from: due)
                item.allDay = due.hour == nil
            }
        }
        if let alarm = native.alarms?.first {
            if let absolute = alarm.absoluteDate, let date = item.date {
                item.notificationMinutes = Int(date.timeIntervalSince(absolute) / 60)
            } else if alarm.absoluteDate == nil { item.notificationMinutes = -Int(alarm.relativeOffset / 60) }
        }
        if let rule = native.recurrenceRules?.first {
            item.repeatRule = [.daily: .daily, .weekly: .weekly, .monthly: .monthly, .yearly: .yearly][rule.frequency] ?? .none
        }
        return item
    }
    func load(events: Set<String>, reminders: Set<String>, focus: Date) async throws -> [Item] {
        var output: [Item] = []
        if authorized(.calendar), !events.isEmpty {
            let calendars = store.calendars(for: .event).filter { events.contains($0.calendarIdentifier) }
            if !calendars.isEmpty {
                let start = Calendar.current.date(byAdding: .year, value: -1, to: focus)!
                let end = Calendar.current.date(byAdding: .year, value: 1, to: focus)!
                let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
                output += store.events(matching: predicate).filter { !PlannerCalendarEntry.owns($0.url) }.map { wrap($0, occurrence: $0.hasRecurrenceRules || $0.isDetached ? $0.occurrenceDate : nil) }
            }
        }
        if authorized(.reminders), !reminders.isEmpty {
            let calendars = store.calendars(for: .reminder).filter { reminders.contains($0.calendarIdentifier) }
            if !calendars.isEmpty {
                let predicate = store.predicateForReminders(in: calendars)
                let values: [EKReminder]? = await withCheckedContinuation { continuation in
                    store.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
                }
                guard let values else { throw PlannerError.message("Reminders could not be refreshed.") }
                output += values.filter { $0.url?.scheme != "lifeos-task" }.map { wrap($0) }
            }
        }
        // Separate copied events with the same external UID across selected calendars.
        let counts = Dictionary(grouping: output, by: \.id)
        return output.map { item in
            guard counts[item.id, default: []].count > 1, let ref = item.apple else { return item }
            var copy = item
            let bytes = Array(SHA256.hash(data: Data((item.id.uuidString + ref.calendarID).utf8)).prefix(16))
            copy.id = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            return copy
        }
    }
    func reminder(withIdentifier identifier: String) -> Item? {
        guard authorized(.reminders), let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else { return nil }
        return wrap(reminder)
    }
    private func resolve(_ item: Item) -> EKCalendarItem? {
        guard let ref = item.apple else { return nil }
        if let occurrence = ref.occurrence, let calendar = store.calendar(withIdentifier: ref.calendarID) {
            // event(withIdentifier:) can return the first instance of a series.
            let anchor = item.date ?? occurrence
            let predicate = store.predicateForEvents(withStart: anchor.addingTimeInterval(-86400), end: max(item.end ?? anchor, anchor).addingTimeInterval(86400), calendars: [calendar])
            return store.events(matching: predicate).first {
                $0.calendarItemExternalIdentifier == ref.external && $0.occurrenceDate == occurrence
            }
        }
        if let native = store.calendarItem(withIdentifier: ref.identifier) { return native }
        return store.calendarItems(withExternalIdentifier: ref.external).first { $0.calendar.calendarIdentifier == ref.calendarID }
    }
    func save(_ edit: Item, previous: Item?, destination: String) throws -> Item {
        guard let calendar = store.calendar(withIdentifier: destination), calendar.allowsContentModifications else {
            throw PlannerError.message("Choose a writable calendar or reminder list in Connections.")
        }
        let previous = previous?.apple == nil ? nil : previous
        let native: EKCalendarItem
        if let previous, previous.apple != nil {
            guard let existing = resolve(previous) else { throw PlannerError.message("This item is no longer available in its Apple account. Refresh the workspace.") }
            native = existing
        } else {
            native = edit.kind == .event ? EKEvent(eventStore: store) : EKReminder(eventStore: store)
        }
        if previous?.apple == nil && native.url == nil {
            var url = URLComponents(string:"lifeos://item/\(edit.id)")
            if let taskID = edit.workBlockFor { url?.queryItems = [URLQueryItem(name:"task", value:taskID.uuidString)] }
            native.url = url?.url
        }
        if native.calendar?.calendarIdentifier != destination { native.calendar = calendar }
        if edit.title != previous?.title { native.title = edit.title }
        if edit.body != previous?.body { native.notes = edit.body }
        if edit.timeZone != previous?.timeZone { native.timeZone = edit.timeZone.flatMap(TimeZone.init(identifier:)) }
        if let event = native as? EKEvent {
            guard let start = edit.date, let end = edit.end, end > start else { throw PlannerError.message("The event must end after it starts.") }
            if edit.allDay != previous?.allDay { event.isAllDay = edit.allDay }
            if start != previous?.date { event.startDate = start }
            if end != previous?.end { event.endDate = end }
        }
        if let reminder = native as? EKReminder {
            if edit.date != previous?.date || edit.allDay != previous?.allDay || edit.timeZone != previous?.timeZone {
                var cal = Calendar.current
                if let zone = edit.timeZone.flatMap(TimeZone.init(identifier:)) { cal.timeZone = zone }
                reminder.dueDateComponents = edit.date.map { cal.dateComponents(edit.allDay ? [.year,.month,.day] : [.year,.month,.day,.hour,.minute,.timeZone], from: $0) }
            }
            if edit.completed != previous?.completed { reminder.isCompleted = edit.completed }
            if edit.priority != previous?.priority { reminder.priority = edit.priority }
        }
        if edit.notificationMinutes != previous?.notificationMinutes {
            native.alarms = edit.notificationMinutes.map { [EKAlarm(relativeOffset: -Double($0) * 60)] }
        }
        if edit.repeatRule != (previous?.repeatRule ?? .none) {
            let frequency: [RepeatRule: EKRecurrenceFrequency] = [.daily: .daily, .weekly: .weekly, .monthly: .monthly, .yearly: .yearly]
            native.recurrenceRules = frequency[edit.repeatRule].map { [EKRecurrenceRule(recurrenceWith: $0, interval: 1, end: nil)] }
        }
        if let event = native as? EKEvent { try store.save(event, span: .thisEvent) }
        if let reminder = native as? EKReminder { try store.save(reminder, commit: true) }
        var result = edit
        result.apple = wrap(native, occurrence: (native as? EKEvent).flatMap { $0.hasRecurrenceRules || $0.isDetached ? $0.occurrenceDate : nil }).apple
        result.sourceName = native.calendar.title
        return result
    }
    func remove(_ item: Item) throws {
        guard let native = resolve(item) else { throw PlannerError.message("This item could not be found in its Apple account.") }
        if let event = native as? EKEvent { try store.remove(event, span: .thisEvent) }
        if let reminder = native as? EKReminder { try store.remove(reminder, commit: true) }
    }
}

extension ApplePlanner {
    /// Exercise the production adapter against disposable lists, with a second EventKit client.
    func verifyRoundTrips() async throws {
        let peer = EKEventStore()
        let suffix = UUID().uuidString.prefix(8)
        guard authorized(.calendar), authorized(.reminders),
              let calendarSource = store.defaultCalendarForNewEvents?.source,
              let reminderSource = store.defaultCalendarForNewReminders()?.source else {
            throw PlannerError.message("Connect Calendar and Reminders and choose writable defaults before checking account sync.")
        }
        let calendar = EKCalendar(for:.event,eventStore:store)
        calendar.source = calendarSource; calendar.title = "LifeOS sync check \(suffix)"
        try store.saveCalendar(calendar,commit:true)
        let list = EKCalendar(for:.reminder,eventStore:store)
        list.source = reminderSource; list.title = "LifeOS sync check \(suffix)"
        do { try store.saveCalendar(list,commit:true) }
        catch { try store.removeCalendar(calendar,commit:true); throw error }
        var problem: Error?
        do {
            let start = Date(timeIntervalSince1970:(Date.now.timeIntervalSince1970/60).rounded()*60 + 3600)
            let item = Item(kind:.event,title:"LifeOS event check",date:start,end:start.addingTimeInterval(1800),timeZone:"America/Los_Angeles",notificationMinutes:15)
            let saved = try save(item,previous:nil,destination:calendar.calendarIdentifier)
            guard let ref = saved.apple, let event = peer.calendarItem(withIdentifier:ref.identifier) as? EKEvent,
                  event.startDate == start, event.endDate == start.addingTimeInterval(1800),
                  event.alarms?.first?.relativeOffset == -900, event.timeZone?.identifier == item.timeZone else {
                throw PlannerError.message("Event fields did not round-trip through EventKit.")
            }
            event.startDate = start.addingTimeInterval(3600); event.endDate = start.addingTimeInterval(5400)
            try peer.save(event,span:.thisEvent)
            guard let peerList = peer.calendar(withIdentifier:list.calendarIdentifier) else { throw PlannerError.message("The test reminder list was unavailable.") }
            let reminder = EKReminder(eventStore:peer); reminder.title = "LifeOS reminder check"; reminder.calendar = peerList
            reminder.dueDateComponents = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute],from:start)
            try peer.save(reminder,commit:true)
            store.refreshSourcesIfNecessary()
            let rows = try await load(events:[calendar.calendarIdentifier],reminders:[list.calendarIdentifier],focus:start)
            guard rows.filter({ $0.kind == .event && $0.date == event.startDate }).count == 1,
                  let task = rows.first(where:{ $0.kind == .task && $0.title == reminder.title }) else {
                throw PlannerError.message("The external edits did not reach the planner.")
            }
            var done = task; done.completed = true
            _ = try save(done,previous:task,destination:list.calendarIdentifier)
            peer.reset()
            guard let checked = peer.calendarItem(withIdentifier:task.apple!.identifier) as? EKReminder, checked.isCompleted else { throw PlannerError.message("Completion did not reach Reminders.") }
            checked.isCompleted = false; try peer.save(checked,commit:true)
            let reopened = try await load(events:[],reminders:[list.calendarIdentifier],focus:start)
            guard reopened.filter({ $0.apple?.external == task.apple?.external && !$0.completed }).count == 1 else { throw PlannerError.message("Reopening the reminder did not round-trip.") }

            let allDay = Item(kind: .task, title: "LifeOS all-day check", body: "Disposable check", date: start, allDay: true, priority: 1)
            let created = try save(allDay, previous: nil, destination: list.calendarIdentifier)
            peer.reset()
            guard let createdRef = created.apple,
                  let nativeTask = peer.calendarItem(withIdentifier: createdRef.identifier) as? EKReminder,
                  let due = nativeTask.dueDateComponents, due.hour == nil,
                  due.day == Calendar.current.component(.day, from: start),
                  nativeTask.priority == 1, nativeTask.notes == allDay.body else {
                throw PlannerError.message("The all-day reminder created in LifeOS did not reach Reminders correctly.")
            }
            try peer.remove(nativeTask, commit: true)
            let afterDeletion = try await load(events: [], reminders: [list.calendarIdentifier], focus: start)
            guard !afterDeletion.contains(where: { $0.apple?.identifier == createdRef.identifier }) else {
                throw PlannerError.message("The externally deleted reminder is still visible in LifeOS.")
            }
            guard let editedEvent = rows.first(where: { $0.kind == .event }) else {
                throw PlannerError.message("The disposable event could not be located.")
            }
            try remove(editedEvent)
            try remove(task)
            peer.reset()
            guard peer.calendarItem(withIdentifier: ref.identifier) == nil,
                  peer.calendarItem(withIdentifier: task.apple!.identifier) == nil else {
                throw PlannerError.message("A deleted test item is still visible in its Apple account.")
            }
        } catch { problem = error }
        // Clean up only the lists created by this check, including their disposable items.
        var cleanupErrors: [String] = []
        for owned in [list,calendar] { do { try store.removeCalendar(owned,commit:true) } catch { cleanupErrors.append(owned.title + ": " + error.localizedDescription) } }
        if !cleanupErrors.isEmpty { throw PlannerError.message("Test cleanup needs attention. " + cleanupErrors.joined(separator:"\n")) }
        if let problem { throw problem }
    }
}
