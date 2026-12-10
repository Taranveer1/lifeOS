import EventKit
import Foundation

/// Only the fields owned by the mobile board travel through Reminders.
struct TaskMirror: Codable, Equatable {
  var title: String
  var due: Date?
  var allDay: Bool
  var completed: Bool
  var planned: String?
  var placement: BoardPlacement?
  var deleted: Bool

  static func merge(base: Self, local: Self, remote: Self) throws -> Self {
    func field<T: Equatable>(_ path: KeyPath<Self, T>) throws -> T {
      let b = base[keyPath: path]
      let l = local[keyPath: path]
      let r = remote[keyPath: path]
      if l == r || r == b { return l }
      if l == b { return r }
      throw BridgeError.conflict(local.title)
    }
    if local.deleted != remote.deleted && local != base && remote != base {
      throw BridgeError.conflict(local.title)
    }
    return try Self(
      title: field(\.title), due: field(\.due), allDay: field(\.allDay),
      completed: field(\.completed), planned: field(\.planned), placement: field(\.placement),
      deleted: field(\.deleted))
  }
}
enum BridgeError: LocalizedError {
  case permission, account, list, waiting
  case conflict(String)
  var errorDescription: String? {
    switch self {
    case .permission: "Allow LifeOS access to Reminders in system settings."
    case .account: "Turn on iCloud Reminders in your Apple Account settings."
    case .waiting:
      "Waiting for the LifeOS Tasks list. Enable iPhone task sync in LifeOS on your Mac."
    case .list:
      "The paired LifeOS list is unavailable or ambiguous. Check your iCloud account and lists in Reminders."
    case .conflict(let title):
      "Both devices edited “\(title)”. Match its values in LifeOS and Reminders, then sync again."
    }
  }
}
@MainActor final class TaskReminderBridge: ObservableObject {
  @Published var status = "Off"
  @Published private(set) var enabled: Bool
  private let prefs: UserDefaults
  private let store = EKEventStore()
  private var busy = false
  private let listName = "LifeOS Tasks"
  init(defaults: UserDefaults = .standard) {
    prefs = defaults
    enabled = defaults.bool(forKey: "taskMirror.enabled")
    if enabled { status = "Waiting to sync" }
  }
  func enable() async {
    do {
      guard try await store.requestFullAccessToReminders() else { throw BridgeError.permission }
      #if os(macOS)
        _ = try list()
      #endif
      enabled = true
      prefs.set(true, forKey: "taskMirror.enabled")
      status = "Ready to sync"
    } catch { status = error.localizedDescription }
  }
  func pause() {
    enabled = false
    prefs.set(false, forKey: "taskMirror.enabled")
    status = "Paused"
  }
  private func list() throws -> EKCalendar {
    if let id = prefs.string(forKey: "taskMirror.list") {
      guard let list = store.calendar(withIdentifier: id), list.allowsContentModifications else {
        throw BridgeError.list
      }
      return list
    }
    let cloud = store.sources.filter {
      $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud")
    }
    guard cloud.count == 1, let source = cloud.first else { throw BridgeError.account }
    let lists = source.calendars(for: .reminder).filter { $0.title == listName }
    guard lists.count <= 1 else { throw BridgeError.list }
    let list: EKCalendar
    if let existing = lists.first {
      list = existing
    } else {
      #if os(macOS)
        list = EKCalendar(for: .reminder, eventStore: store)
        list.source = source
        list.title = listName
        try store.saveCalendar(list, commit: true)
      #else
        throw BridgeError.waiting
      #endif
    }
    prefs.set(list.calendarIdentifier, forKey: "taskMirror.list")
    return list
  }
  private struct Meta: Codable {
    var id: UUID
    var planned: String?
    var placement: BoardPlacement?
  }
  private struct Local {
    var url: URL
    var revision: Int
    var value: TaskMirror
  }
  private struct Cursor: Codable { var values = [UUID: TaskMirror]() }
  private func record(_ r: EKReminder) -> (UUID, TaskMirror)? {
    guard let url = r.url, url.scheme == "lifeos-task",
      let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(
        where: { $0.name == "record" })?.value,
      let data = Data(base64Encoded: token),
      let meta = try? JSONDecoder().decode(Meta.self, from: data)
    else { return nil }
    var cal = r.dueDateComponents?.calendar ?? Calendar.current
    if let zone = r.dueDateComponents?.timeZone { cal.timeZone = zone }
    return (
      meta.id,
      TaskMirror(
        title: r.title ?? "", due: r.dueDateComponents.flatMap { cal.date(from: $0) },
        allDay: r.dueDateComponents != nil && r.dueDateComponents?.hour == nil,
        completed: r.isCompleted, planned: meta.planned, placement: meta.placement, deleted: false)
    )
  }
  private func push(_ v: TaskMirror, id: UUID, existing: EKReminder?, list: EKCalendar) throws {
    if v.deleted {
      if let existing { try store.remove(existing, commit: true) }
      return
    }
    let r = existing ?? EKReminder(eventStore: store)
    r.calendar = list
    r.title = v.title
    var url = URLComponents()
    url.scheme = "lifeos-task"
    url.host = "item"
    url.queryItems = [
      URLQueryItem(
        name: "record",
        value: try JSONEncoder().encode(Meta(id: id, planned: v.planned, placement: v.placement))
          .base64EncodedString())
    ]
    r.url = url.url
    r.dueDateComponents = v.due.map {
      Calendar.current.dateComponents(
        v.allDay
          ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute, .second, .timeZone],
        from: $0)
    }
    r.isCompleted = v.completed
    try store.save(r, commit: true)
  }
  private func localRecords(_ roots: [URL]) throws -> [UUID: [Local]] {
    var all = [UUID: [Local]]()
    for root in roots {
      let items = root.appendingPathComponent("Items")
      for file in try FileManager.default.contentsOfDirectory(
        at: items, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey])
      {
        if file.pathExtension == "icloud"
          || (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
            .ubiquitousItemDownloadingStatus) == .notDownloaded
        {
          try? FileManager.default.startDownloadingUbiquitousItem(at: file)
          throw TaskFileError.downloading
        }
        guard file.pathExtension == "json" else { continue }
        let raw = try WorkspaceTaskFile.coordinatedObject(file)
        guard raw["kind"] as? String == "task", raw["groupType"] == nil, raw["savedView"] == nil,
          raw["apple"] == nil, raw["remote"] == nil, raw["sharedRevision"] == nil,
          ["foodEntry", "grocery", "meal", "workout", "nutrientGoals"].allSatisfy({ raw[$0] == nil }
          ), raw["readOnly"] as? Bool != true,
          let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
          let title = raw["title"] as? String, let revision = raw["revision"] as? Int
        else { continue }
        let placement = try raw["boardPlacement"].map {
          try JSONDecoder().decode(
            BoardPlacement.self, from: JSONSerialization.data(withJSONObject: $0))
        }
        let due = (raw["date"] as? Double).map {
          Date(timeIntervalSinceReferenceDate: $0.rounded(.down))
        }
        let value = TaskMirror(
          title: title, due: due, allDay: due != nil && raw["allDay"] as? Bool == true,
          completed: raw["completed"] as? Bool == true, planned: raw["plannedDay"] as? String,
          placement: placement, deleted: raw["deleted"] as? Bool == true || raw["archivedAt"] != nil
        )
        all[id, default: []].append(Local(url: file, revision: revision, value: value))
      }
    }
    return all
  }
  private func apply(_ v: TaskMirror, id: UUID, old: Local?, root: URL) throws {
    let file =
      old?.url
      ?? root.appendingPathComponent("Items").appendingPathComponent(id.uuidString + ".json")
    try WorkspaceTaskFile.coordinate(file) { url in
      let stamp = Date.now.timeIntervalSinceReferenceDate
      var raw: [String: Any]
      if let old {
        raw = try WorkspaceTaskFile.object(at: url)
        guard raw["revision"] as? Int == old.revision else { throw TaskFileError.changed }
      } else {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw TaskFileError.changed }
        raw = WorkspaceTaskFile.blank(id: id, title: v.title, stamp: stamp)
      }
      raw["title"] = v.title
      raw["date"] = v.due?.timeIntervalSinceReferenceDate
      raw["allDay"] = v.allDay
      raw["plannedDay"] = v.planned
      raw["boardPlacement"] = try v.placement.map {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
      }
      if (raw["completed"] as? Bool) != v.completed {
        raw["completedAt"] = v.completed ? stamp : nil
      }
      raw["completed"] = v.completed
      raw["deleted"] = v.deleted
      raw["modified"] = stamp
      raw["revision"] = (old?.revision ?? 0) + 1
      try WorkspaceTaskFile.write(raw, to: url)
    }
  }

  func sync(roots: [URL]) async {
    guard enabled, !busy, let root = roots.first else { return }
    #if os(macOS)
      if let bound = prefs.string(forKey: "taskMirror.root"), bound != root.standardizedFileURL.path
      {
        status = "This workspace is local. Open the workspace paired with your iPhone to sync."
        return
      }
      prefs.set(root.standardizedFileURL.path, forKey: "taskMirror.root")
    #endif
    busy = true
    defer { busy = false }
    do {
      guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
        throw BridgeError.permission
      }
      let list = try list()
      let key = "taskMirror.state." + list.calendarIdentifier
      let rows: [EKReminder]? = await withCheckedContinuation { continuation in
        store.fetchReminders(matching: store.predicateForReminders(in: [list])) {
          continuation.resume(returning: $0)
        }
      }
      guard let rows, enabled else { return }
      var remote = [UUID: (EKReminder, TaskMirror)]()
      var duplicates = [EKReminder]()
      for r in rows {
        if let (id, v) = record(r) {
          if let other = remote[id] {
            guard other.1 == v else { throw BridgeError.conflict(v.title) }
            duplicates.append(r)
          } else {
            remote[id] = (r, v)
          }
        }
      }
      let conflict = try reconcile(roots: roots, remote: remote.mapValues { $0.1 }, key: key) {
        id, desired in
        try push(desired, id: id, existing: remote[id]?.0, list: list)
      }
      for duplicate in duplicates { try store.remove(duplicate, commit: true) }
      status = conflict ?? "Synced at " + Date.now.formatted(date: .omitted, time: .shortened)
    } catch { status = error.localizedDescription }
  }
  /// The local task files double as the offline queue. Advance each baseline only after both writes succeed.
  func reconcile(
    roots: [URL], remote: [UUID: TaskMirror], key: String, send: (UUID, TaskMirror) throws -> Void
  ) throws -> String? {
    guard let root = roots.first else { throw TaskFileError.invalidFolder }
    var cursor =
      try prefs.data(forKey: key).map { try JSONDecoder().decode(Cursor.self, from: $0) }
      ?? Cursor()
    let locals = try localRecords(Array(Set(roots)))
    var conflict: String?
    for id in Set(locals.keys).union(remote.keys) {
      let copies = locals[id] ?? []
      let base = cursor.values[id]
      var received = remote[id]
      if received == nil, var previous = base {
        previous.deleted = true
        received = previous
      }
      var combined = received
      do {
        for copy in copies {
          if let other = combined, other != copy.value {
            guard let base else { throw BridgeError.conflict(copy.value.title) }
            combined = try TaskMirror.merge(base: base, local: copy.value, remote: other)
          } else {
            combined = copy.value
          }
        }
      } catch {
        conflict = error.localizedDescription
        continue
      }
      guard let desired = combined else { continue }
      if copies.isEmpty && !desired.deleted { try apply(desired, id: id, old: nil, root: root) }
      for copy in copies where copy.value != desired {
        try apply(desired, id: id, old: copy, root: root)
      }
      if desired != received { try send(id, desired) }
      if cursor.values[id] != desired {
        cursor.values[id] = desired
        prefs.set(try JSONEncoder().encode(cursor), forKey: key)
      }
    }
    return conflict
  }

}
