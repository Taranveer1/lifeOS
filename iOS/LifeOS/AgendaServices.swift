import EventKit
import SwiftUI
import UserNotifications

enum AgendaError: LocalizedError {
  case conflict, permission, outdated, persistence
  var errorDescription: String? {
    switch self {
    case .conflict: "That time is now occupied. Choose another slot."
    case .permission:
      "Enable full calendar access in Settings to check availability and publish sessions."
    case .outdated: "This session changed. Reopen it to schedule again."
    case .persistence: "The change could not be saved."
    }
  }
}
@MainActor final class AgendaService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
  let events = EKEventStore()
  @Published var connected = EKEventStore.authorizationStatus(for: .event) == .fullAccess
  @Published var destination: String?
  @Published var alertError: String?
  private var scheduling: Task<Void, Never>?
  override init() {
    super.init()
    UNUserNotificationCenter.current().delegate = self
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    let route = response.notification.request.content.userInfo["route"] as? String
    await MainActor.run { self.destination = route }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
  func refreshAccess() { connected = EKEventStore.authorizationStatus(for: .event) == .fullAccess }
  func connect() async throws {
    connected = try await events.requestFullAccessToEvents()
    if !connected { throw AgendaError.permission }
  }
  func busy(from start: Date, to end: Date, excluding: UUID?, blocks: [PlanBlock]) -> [DateInterval]
  {
    var intervals = blocks.filter { $0.id != excluding && $0.start < end && $0.end > start }.map {
      DateInterval(start: $0.start, end: $0.end)
    }
    if connected {
      let marker = excluding.map { "lifeos://session/\($0.uuidString)" }
      intervals += events.events(
        matching: events.predicateForEvents(withStart: start, end: end, calendars: nil)
      ).filter {
        $0.availability != .free && $0.status != .canceled
          && (marker == nil || $0.url?.absoluteString != marker)
      }.map { DateInterval(start: $0.startDate, end: $0.endDate) }
    }
    return intervals
  }
  func slots(for block: PlanBlock, after: Date, blocks: [PlanBlock]) -> [Date] {
    let cal = Calendar.current
    let start = max(after, Date.now)
    let end = cal.date(byAdding: .day, value: 8, to: start)!
    let occupied = busy(from: start, to: end, excluding: block.id, blocks: blocks)
    var cursor = Date(timeIntervalSince1970: ceil(start.timeIntervalSince1970 / 900) * 900)
    var result: [Date] = []
    while cursor < end && result.count < 3 {
      let stop = cursor.addingTimeInterval(Double(block.minutes * 60))
      if cal.component(.hour, from: cursor) >= 6, cal.component(.hour, from: stop) <= 21,
        cal.isDate(cursor, inSameDayAs: stop),
        !occupied.contains(where: { $0.start < stop && $0.end > cursor })
      {
        result.append(cursor)
        cursor = stop
      } else {
        cursor = cursor.addingTimeInterval(900)
      }
    }
    return result
  }
  func save(_ draft: PlanBlock, previous: PlanBlock?, journal: Journal, publish: Bool) throws {
    let blocks = journal.data.blocks ?? []
    guard draft.start > .now, (1...720).contains(draft.minutes),
      blocks.first(where: { $0.id == draft.id }) == previous
    else { throw AgendaError.outdated }
    guard
      !busy(from: draft.start, to: draft.end, excluding: draft.id, blocks: blocks).contains(where: {
        $0.start < draft.end && $0.end > draft.start
      })
    else { throw AgendaError.conflict }
    var saved = draft
    if publish || previous?.eventID != nil {
      guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
        throw AgendaError.permission
      }
      let marker = URL(string: "lifeos://session/\(draft.id.uuidString)")!
      let dates = Set([previous?.start ?? draft.start, draft.start])
      let candidates = dates.flatMap { near in
        events.events(
          matching: events.predicateForEvents(
            withStart: near.addingTimeInterval(-86400), end: near.addingTimeInterval(86400),
            calendars: nil))
      }
      let linked = previous?.eventID.flatMap { events.event(withIdentifier: $0) }
      let event =
        (linked?.url == marker ? linked : nil) ?? candidates.first { $0.url == marker }
        ?? EKEvent(eventStore: events)
      if event.calendar == nil { event.calendar = events.defaultCalendarForNewEvents }
      guard event.calendar?.allowsContentModifications == true else { throw AgendaError.permission }
      event.url = marker
      event.title = draft.title
      event.startDate = draft.start
      event.endDate = draft.end
      try events.save(event, span: .thisEvent)
      saved.eventID = event.eventIdentifier
    }
    guard
      journal.change({ data in
        var list = data.blocks ?? []
        list.removeAll { $0.id == saved.id }
        list.append(saved)
        data.blocks = list
      })
    else { throw AgendaError.persistence }
  }

  static func reminders(data: JournalData, tasks: [WorkspaceTask], now: Date) -> [(
    String, Date, String, String, String
  )] {
    let settings = data.reminders ?? ReminderSettings()
    var wanted: [(String, Date, String, String, String)] = []
    let cal = Calendar.current
    func add(_ id: String, _ date: Date, _ title: String, _ body: String, _ route: String) {
      guard date > now, settings.permits(date) else { return }
      wanted.append(("lifeos.agenda." + id, date, title, body, route))
    }
    if settings.enabled {
      for offset in 0..<8 {
        let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!
        let key = String(Int(day.timeIntervalSince1970))
        func at(_ hour: Int) -> Date {
          cal.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        }
        let blocks = (data.blocks ?? []).filter {
          !$0.completed && cal.isDate($0.start, inSameDayAs: day)
        }
        let due = tasks.filter {
          !$0.completed
            && ($0.date.map { cal.isDate($0, inSameDayAs: day) }
              ?? (offset == 0 && $0.lane(on: day) == .today))
        }
        if settings.morning != false { add(
          "digest" + key, at(settings.digest), "Your LifeOS agenda",
          "\(blocks.count) scheduled sessions · \(due.count) tasks", "day:\(key)") }
        for (meal, hour) in [
          (Meal.breakfast, settings.breakfast), (.lunch, settings.lunch),
          (.dinner, settings.dinner),
        ]
        where settings.meals != false && !data.entries.contains(where: {
          $0.meal == meal && cal.isDate($0.date, inSameDayAs: day)
        }) {
          add(
            meal.rawValue + key, at(hour), "Log \(meal.rawValue.lowercased())",
            "Scan a package or add your meal.", "food:\(key):\(meal.rawValue)")
        }
        for block in blocks where settings.training != false {
          add(
            block.id.uuidString, block.start.addingTimeInterval(Double(-settings.lead * 60)),
            block.title, "Starts at \(block.start.formatted(date: .omitted,time: .shortened))",
            "block:\(block.id.uuidString)")
        }
        for task in due where settings.tasks != false {
          add(
            "task" + task.id.lastPathComponent + key,
            task.date.flatMap { cal.startOfDay(for: $0) == $0 ? nil : $0 } ?? at(9), task.title,
            "On your task list today", "task:\(task.id.lastPathComponent)")
        }
      }
    }
    for item in data.pantry ?? [] where settings.pantry != false {
      guard let when = item.alertDate(quiet: settings) else { continue }
      add(
        "pantry" + item.id.uuidString, when, item.name,
        item.dateText.components(separatedBy: " · ").first ?? item.dateLabel,
        "pantry:\(item.id.uuidString)")
    }
    return Array(wanted.sorted { $0.1 < $1.1 }.prefix(60))
  }

  func reconcile(journal: Journal, board: PhoneTasks) {
    scheduling?.cancel()
    scheduling = Task {
      let center = UNUserNotificationCenter.current()
      let existing = await center.pendingNotificationRequests().filter {
        $0.identifier.hasPrefix("lifeos.agenda.")
      }
      guard !Task.isCancelled else { return }
      let desired = Self.reminders(data: journal.data, tasks: board.tasks, now: .now)
      let cal = Calendar.current
      let ids = Set(desired.map { $0.0 })
      center.removePendingNotificationRequests(
        withIdentifiers: existing.map(\.identifier).filter { !ids.contains($0) })
      for (id, date, title, body, route) in desired {
        guard !Task.isCancelled else { return }
        let parts = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        if existing.contains(where: {
          $0.identifier == id && $0.content.title == title && $0.content.body == body
            && ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents == parts
        }) {
          continue
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["route": route]
        do {
          try await center.add(
            UNNotificationRequest(
              identifier: id, content: content,
              trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        } catch {
          alertError = "Reminders could not be scheduled. Check notification access in Settings."
        }
      }
    }
  }
}
