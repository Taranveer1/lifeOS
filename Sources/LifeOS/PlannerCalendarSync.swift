import Foundation
import EventKit

/// A planner-owned calendar entry retains the identity of its source through edits and rescheduling.
struct PlannerCalendarEntry: Equatable {
    enum Role: String, Codable { case deadline, planned, habit, event }
    let itemID: UUID
    let role: Role
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let timeZone: String
    let repeatRule: RepeatRule
    let free: Bool
    let reminderList: String?

    var marker: URL {
        var url = URLComponents()
        url.scheme = "lifeos"
        url.host = "item"
        url.path = "/" + itemID.uuidString
        url.queryItems = [URLQueryItem(name: "plannerCalendar", value: role.rawValue)]
        return url.url!
    }

    static func owns(_ url: URL?) -> Bool {
        guard let url, url.scheme == "lifeos", url.host == "item",
              UUID(uuidString: url.lastPathComponent) != nil,
              let role = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "plannerCalendar" })?.value else { return false }
        return Role(rawValue: role) != nil
    }

    static func from(_ item: Item, calendar: Calendar = .current) -> [Self] {
        guard !item.deleted else { return [] }
        var zoneCalendar = calendar
        if let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) { zoneCalendar.timeZone = zone }
        func entry(_ role: Role, _ title: String, _ start: Date, allDay: Bool, end: Date?, rule: RepeatRule, free: Bool) -> Self {
            let cal = role == .planned ? calendar : zoneCalendar
            let begin = allDay ? cal.startOfDay(for: start) : start
            let finish: Date
            if allDay {
                let boundary = end.map { cal.startOfDay(for: $0) }
                finish = boundary.flatMap { $0 > begin ? $0 : nil } ?? cal.date(byAdding: .day, value: 1, to: begin)!
            } else {
                finish = end.flatMap { $0 > begin ? $0 : nil } ?? begin.addingTimeInterval(role == .deadline ? 60 : 15 * 60)
            }
            return Self(itemID: item.id, role: role, title: title, start: begin, end: finish, allDay: allDay,
                        timeZone: cal.timeZone.identifier, repeatRule: rule, free: free, reminderList: item.kind == .task ? item.apple?.calendarID : nil)
        }
        switch item.kind {
        case .task where !item.completed:
            var result: [Self] = []
            if let due = item.date {
                result.append(entry(.deadline, "Due · " + item.title, due, allDay: item.allDay, end: nil, rule: .none, free: true))
            }
            if let key = item.plannedDay, item.date.map({ Item.dayKey($0, calendar: calendar) }) != key {
                let parts = key.split(separator: "-").compactMap { Int($0) }
                if parts.count == 3, let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
                   Item.dayKey(day, calendar: calendar) == key {
                    result.append(entry(.planned, "Planned · " + item.title, day, allDay: true, end: nil, rule: .none, free: true))
                }
            }
            return result
        case .habit:
            guard let date = item.date else { return [] }
            return [entry(.habit, item.title, date, allDay: item.allDay, end: item.end,
                          rule: item.repeatRule == .none ? .daily : item.repeatRule, free: item.allDay)]
        case .event where item.apple == nil && item.remote == nil:
            guard let date = item.date else { return [] }
            return [entry(.event, item.title, date, allDay: item.allDay, end: item.end,
                          rule: item.repeatRule, free: item.availableDuringEvent == true)]
        default: return []
        }
    }
}

struct CalendarPublicationLink: Codable, Equatable {
    let itemID: UUID
    let identifier: String
    let start: Date
    let reminderList: String?
}

struct CalendarPublicationIndex: Codable, Equatable {
    var calendarID: String?
    var links: [String: CalendarPublicationLink] = [:]
}

struct CalendarPublicationResult {
    var calendar = "LifeOS Planner"
    var created = 0
    var updated = 0
    var removed = 0
    var unchanged = 0
    var summary: String { "\(calendar) · \(created) added, \(updated) updated, \(removed) removed, \(unchanged) current" }
}

enum CalendarPublicationChange { case created, updated, unchanged }

@MainActor protocol CalendarPublicationStore {
    func publicationTarget(knownID: String?, destination: String?, entries: [PlannerCalendarEntry]) throws -> SourceList
    func publish(_ entry: PlannerCalendarEntry, to calendar: String, previous: CalendarPublicationLink?) throws -> (CalendarPublicationLink, CalendarPublicationChange)
    func unpublish(marker: String, link: CalendarPublicationLink, calendar: String) throws -> Bool
}

@MainActor struct CalendarPublication {
    let store: CalendarPublicationStore
    let indexURL: URL

    func reconcile(items: [Item], confirmedReminderLists: Set<String>, destination: String?) throws -> CalendarPublicationResult {
        let entries = items.flatMap { PlannerCalendarEntry.from($0) }
        let known = Set(items.map(\.id))
        // The GUI and MCP processes can publish the same edit. Keep identity lookup, account
        // writes and the device-local EventKit identifiers inside one coordinated transaction.
        try FileManager.default.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var result: Result<CalendarPublicationResult, Error>?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: indexURL, options: .forMerging, error: &coordinationError) { file in
            result = Result {
                var index = try FileManager.default.fileExists(atPath: file.path)
                    ? JSONDecoder().decode(CalendarPublicationIndex.self, from: Data(contentsOf: file)) : CalendarPublicationIndex()
                var report = CalendarPublicationResult()
                guard !entries.isEmpty || !index.links.isEmpty else { return report }
                let target = try store.publicationTarget(knownID: index.calendarID, destination: destination, entries: entries)
                report.calendar = "\(target.title) (\(target.account))"
                func persist() throws { try JSONEncoder().encode(index).write(to: file, options: .atomic) }
                if index.calendarID != target.id {
                    index.calendarID = target.id
                    try persist()
                }
                var desired = Set<String>()
                for entry in entries {
                    let key = entry.marker.absoluteString
                    desired.insert(key)
                    let (link, change) = try store.publish(entry, to: target.id, previous: index.links[key])
                    switch change {
                    case .created: report.created += 1
                    case .updated: report.updated += 1
                    case .unchanged: report.unchanged += 1
                    }
                    if link != index.links[key] { index.links[key] = link; try persist() }
                }
                for (marker, link) in index.links where !desired.contains(marker) {
                    // A missing iCloud file or an inaccessible list isn't proof of deletion. Local
                    // deletions have tombstones; an external deletion needs a successful list read.
                    guard known.contains(link.itemID) || link.reminderList.map(confirmedReminderLists.contains) == true else { continue }
                    if try store.unpublish(marker: marker, link: link, calendar: target.id) { report.removed += 1 }
                    index.links.removeValue(forKey: marker)
                    try persist()
                }
                return report
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw PlannerError.message("Could not coordinate the calendar sync index.") }
        return try result.get()
    }
}

extension ApplePlanner: CalendarPublicationStore {
    func publicationTarget(knownID: String?, destination: String?, entries: [PlannerCalendarEntry]) throws -> SourceList {
        func target(_ calendar: EKCalendar) -> SourceList {
            SourceList(id: calendar.calendarIdentifier, title: calendar.title, account: calendar.source.title, writable: calendar.allowsContentModifications)
        }
        if let knownID, let calendar = store.calendar(withIdentifier: knownID) {
            guard calendar.allowsContentModifications else { throw PlannerError.message("LifeOS Planner is read-only. Restore write access in Apple Calendar.") }
            return target(calendar)
        }
        let calendars = store.calendars(for: .event).filter(\.allowsContentModifications)
        let sources = store.sources.filter { source in calendars.contains { $0.source.sourceIdentifier == source.sourceIdentifier } }
        let cloud = sources.filter { $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveCompare("iCloud") == .orderedSame }
        let candidates = cloud.isEmpty ? sources.filter { $0.sourceType == .local } : cloud
        let selectedSource = destination.flatMap(store.calendar(withIdentifier:))?.source.sourceIdentifier
        guard let source = candidates.first(where: { $0.sourceIdentifier == selectedSource }) ?? (candidates.count == 1 ? candidates.first : nil) else {
            throw PlannerError.message("Connect a writable personal iCloud or On My Mac calendar to publish your planner.")
        }
        // On another Mac only adopt a calendar that contains our exact source markers.
        let matches = calendars.filter { existing in
            existing.source.sourceIdentifier == source.sourceIdentifier && existing.title == "LifeOS Planner" &&
            entries.contains { firstPublishedEvent(marker: $0.marker.absoluteString, in: existing, previous: nil, dates: [$0.start]) != nil }
        }
        if matches.count == 1 { return target(matches[0]) }
        guard knownID == nil, matches.isEmpty else {
            throw PlannerError.message("Could not identify the original LifeOS Planner calendar. Reconnect its account in Apple Calendar and sync again.")
        }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "LifeOS Planner"
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return target(calendar)
    }

    private func firstPublishedEvent(marker: String, in calendar: EKCalendar, previous: CalendarPublicationLink?, dates: [Date]) -> EKEvent? {
        func matches(_ event: EKEvent) -> Bool {
            event.calendar.calendarIdentifier == calendar.calendarIdentifier && event.url?.absoluteString == marker
        }
        if let id = previous?.identifier, let event = store.event(withIdentifier: id), matches(event) { return event }
        // EventKit IDs may change after an account refresh. Recover the series at the old
        // or new anchor and resolve its first occurrence before changing future events.
        for date in Set(dates) {
            let predicate = store.predicateForEvents(withStart: date.addingTimeInterval(-86400), end: date.addingTimeInterval(86400), calendars: [calendar])
            for occurrence in store.events(matching: predicate) where matches(occurrence) {
                if let id = occurrence.eventIdentifier, let event = store.event(withIdentifier: id), matches(event) { return event }
            }
        }
        return nil
    }

    func publish(_ entry: PlannerCalendarEntry, to calendarID: String, previous: CalendarPublicationLink?) throws -> (CalendarPublicationLink, CalendarPublicationChange) {
        guard let calendar = store.calendar(withIdentifier: calendarID), calendar.allowsContentModifications else {
            throw PlannerError.message("LifeOS Planner is unavailable in Apple Calendar.")
        }
        let old = firstPublishedEvent(marker: entry.marker.absoluteString, in: calendar, previous: previous, dates: [entry.start, previous?.start].compactMap { $0 })
        let event = old ?? EKEvent(eventStore: store)
        let frequency = frequency(for: entry)
        let matches = old.map { matchesEntry($0, entry, in: calendar) } ?? false
        let supportsAvailability = calendar.supportedEventAvailabilities.contains(entry.free ? .free : .busy)
        if !matches {
            if old == nil, let id = previous?.identifier, let existing = store.event(withIdentifier: id),
               existing.calendar.calendarIdentifier == calendarID, existing.url?.absoluteString != entry.marker.absoluteString {
                throw PlannerError.message("A published event lost its LifeOS link in Apple Calendar. Restore its link or delete that copy to retry.")
            }
            let span: EKSpan = event.hasRecurrenceRules || frequency != nil ? .futureEvents : .thisEvent
            event.calendar = calendar
            event.title = entry.title
            event.isAllDay = entry.allDay
            event.timeZone = entry.allDay ? nil : TimeZone(identifier: entry.timeZone)
            event.startDate = entry.start
            event.endDate = entry.end
            event.url = entry.marker
            if supportsAvailability { event.availability = entry.free ? .free : .busy }
            event.recurrenceRules = frequency.map { [EKRecurrenceRule(recurrenceWith: $0, interval: 1, end: nil)] }
            try store.save(event, span: span, commit: true)
        }
        guard let id = event.eventIdentifier else { throw PlannerError.message("Apple Calendar did not return the synced event identifier.") }
        let link = CalendarPublicationLink(itemID: entry.itemID, identifier: id, start: entry.start, reminderList: entry.reminderList)
        return (link, old == nil ? .created : matches ? .unchanged : .updated)
    }

    private func frequency(for entry: PlannerCalendarEntry) -> EKRecurrenceFrequency? {
        switch entry.repeatRule {
        case .none: nil
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
    }

    private func matchesEntry(_ event: EKEvent, _ entry: PlannerCalendarEntry, in calendar: EKCalendar) -> Bool {
        let rules = event.recurrenceRules ?? []
        let matchesRule = frequency(for: entry).map { rules.count == 1 && rules[0].frequency == $0 && rules[0].interval == 1 && rules[0].recurrenceEnd == nil } ?? rules.isEmpty
        let availability: EKEventAvailability = entry.free ? .free : .busy
        let supportsAvailability = calendar.supportedEventAvailabilities.contains(entry.free ? .free : .busy)
        return event.title == entry.title && event.isAllDay == entry.allDay &&
            abs(event.startDate.timeIntervalSince(entry.start)) < 1 && abs(event.endDate.timeIntervalSince(entry.end)) < 1 &&
            (entry.allDay || (event.timeZone ?? .current).identifier == entry.timeZone) && matchesRule &&
            (!supportsAvailability || event.availability == availability)
    }

    /// Use a separate EventKit store to confirm account writes without re-saving anything.
    func verifyPublication(items: [Item], indexURL: URL) throws -> String {
        let entries = items.flatMap { PlannerCalendarEntry.from($0) }
        var counts: [PlannerCalendarEntry.Role: Int] = [:]
        if !entries.isEmpty {
            let index = try JSONDecoder().decode(CalendarPublicationIndex.self, from: Data(contentsOf: indexURL))
            guard let id = index.calendarID, let calendar = store.calendar(withIdentifier: id) else {
                throw PlannerError.message("The published calendar is not visible to Apple Calendar yet.")
            }
            for entry in entries {
                let marker = entry.marker.absoluteString
                guard let event = firstPublishedEvent(marker: marker, in: calendar, previous: index.links[marker], dates: [entry.start]),
                      matchesEntry(event, entry, in: calendar) else {
                    throw PlannerError.message("Apple Calendar has not confirmed every planner entry yet. Sync again to verify.")
                }
                counts[entry.role, default: 0] += 1
            }
        }
        return "Verified in Apple Calendar · " + [
            "\(counts[.deadline, default: 0]) deadlines", "\(counts[.planned, default: 0]) planned days",
            "\(counts[.habit, default: 0]) habit series", "\(counts[.event, default: 0]) local events"
        ].joined(separator: ", ")
    }

    func unpublish(marker: String, link: CalendarPublicationLink, calendar calendarID: String) throws -> Bool {
        guard let calendar = store.calendar(withIdentifier: calendarID), calendar.allowsContentModifications else {
            throw PlannerError.message("LifeOS Planner is unavailable in Apple Calendar.")
        }
        guard let event = firstPublishedEvent(marker: marker, in: calendar, previous: link, dates: [link.start]) else { return false }
        try store.remove(event, span: event.hasRecurrenceRules ? .futureEvents : .thisEvent, commit: true)
        return true
    }
}
