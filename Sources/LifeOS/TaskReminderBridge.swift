import EventKit
import Foundation
import SwiftUI

/// Only the fields owned by the mobile board travel through Reminders.
struct TaskMirror: Codable, Equatable {
  var title: String
  var due: Date?
  var allDay: Bool
  var completed: Bool
  var planned: String?
  var placement: BoardPlacement?
  var deleted: Bool
  // A nil version identifies older clients that never supplied these fields.
  var version: Int?
  var folder: String?
  var estimate: Int?
  var rank: Double?
  var completedAt: Date?
  var timeZone: String?
  var state: String?

  func fillingLegacyFields(from other: Self) -> Self {
    guard version == nil else { return self }
    var value = self
    value.version = 2
    value.folder = other.folder
    value.estimate = other.estimate
    value.rank = other.rank
    value.completedAt = completed ? (completedAt ?? other.completedAt) : nil
    value.timeZone = other.timeZone
    value.state = other.state
    return value
  }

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
      deleted: field(\.deleted), version: field(\.version), folder: field(\.folder),
      estimate: field(\.estimate), rank: field(\.rank), completedAt: field(\.completedAt),
      timeZone: field(\.timeZone), state: field(\.state))
  }
}
enum BridgeError: LocalizedError {
  case permission, account, list, waiting, unreadable
  case conflict(String)
  var errorDescription: String? {
    switch self {
    case .unreadable: "Reminders could not be verified. Your local tasks are safe. Retry sync."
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
  struct Review: Identifiable, Equatable {
    let id: UUID
    let local: TaskMirror
    let remote: TaskMirror?
    let key: String
    let copies: [TaskMirror]
  }
  enum Choice { case local, remote }
  var legacyEstimates: [String: Int] = [:]
  var legacyOrder: [String] = []
  @Published private(set) var reviews: [Review] = []
  private var choices: [UUID: (Review, Choice)] = [:]
  @Published private(set) var issue: String?
  @Published private(set) var lastSuccess: Date?
  @Published var status = "Off"
  func resolve(_ review: Review, using choice: Choice) {
    choices[review.id] = (review, choice)
  }
  private func fail(_ reason: String) {
    status = reason
    issue = reason
  }
  @Published private(set) var enabled: Bool
  private let prefs: UserDefaults
  private let store = EKEventStore()
  private var busy = false
  private let listName = "LifeOS Tasks"
  init(defaults: UserDefaults = .standard) {
    prefs = defaults
    // An older client treats a deletion marker as a completed task. Hold existing
    // pairings locally until the owner has updated both apps and reconnects.
    enabled = defaults.bool(forKey: "taskMirror.enabled") && defaults.integer(forKey: "taskMirror.format") == 2
    lastSuccess = defaults.object(forKey: "taskMirror.lastSuccess") as? Date
    if enabled { status = "Waiting to sync" }
    else if defaults.string(forKey: "taskMirror.list") != nil || defaults.bool(forKey: "taskMirror.enabled") {
      status = "Paused"
    }
  }
  func enable() async {
    do {
      guard try await store.requestFullAccessToReminders() else { throw BridgeError.permission }
      #if os(macOS)
        _ = try list()
      #endif
      enabled = true
      prefs.set(2, forKey: "taskMirror.format")
      prefs.set(true, forKey: "taskMirror.enabled")
      status = "Ready to sync"
    } catch { status = error.localizedDescription }
  }
  func pause() {
    enabled = false
    prefs.set(false, forKey: "taskMirror.enabled")
    issue = nil
    choices.removeAll()
    reviews.removeAll()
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
    var version: Int?
    var folder: String?
    var estimate: Int?
    var rank: Double?
    var completedAt: Date?
    var timeZone: String?
    var state: String?
    var deleted: Bool?
    var wasCompleted: Bool?
  }
  private struct Local {
    var url: URL
    var revision: Int
    var value: TaskMirror
    var needsMigration: Bool
  }

  /// Only consult the old phone overrides until the first successful metadata exchange.
  func remainingLegacyEstimates() -> [String: Int] {
    guard !legacyEstimates.isEmpty, let list = prefs.string(forKey: "taskMirror.list"),
          let data = prefs.data(forKey: "taskMirror.state." + list),
          let cursor = try? JSONDecoder().decode(Cursor.self, from: data) else { return legacyEstimates }
    return legacyEstimates.filter { name, _ in
      guard let id = UUID(uuidString: (name as NSString).deletingPathExtension) else { return false }
      return cursor.values[id]?.version == nil
    }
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
    let deleted = meta.deleted == true
    let completed = deleted ? (meta.wasCompleted ?? false) : r.isCompleted
    let completion = completed ? (meta.completedAt ?? r.completionDate) : nil
    guard (meta.version == nil || meta.version == 2), (meta.estimate ?? 1) > 0,
          ["Open", "Waiting", "In progress"].contains(meta.state ?? "Open"),
          meta.version == nil || (meta.folder != nil && meta.rank != nil && meta.state != nil)
    else { return nil }
    return (
      meta.id,
      TaskMirror(
        title: r.title ?? "", due: r.dueDateComponents.flatMap { cal.date(from: $0) },
        allDay: r.dueDateComponents != nil && r.dueDateComponents?.hour == nil,
        completed: completed, planned: meta.planned, placement: meta.placement, deleted: deleted,
        version: meta.version, folder: meta.folder, estimate: meta.estimate, rank: meta.rank,
        completedAt: completion.map { Date(timeIntervalSinceReferenceDate: $0.timeIntervalSinceReferenceDate.rounded(.down)) },
        timeZone: meta.timeZone, state: meta.state)
    )
  }
  private func push(_ v: TaskMirror, id: UUID, existing: EKReminder?, list: EKCalendar) throws {
    // Keep an explicit, completed tombstone. A missing row alone cannot prove deletion.
    let r = existing ?? EKReminder(eventStore: store)
    r.calendar = list
    r.title = v.title
    var url = URLComponents()
    url.scheme = "lifeos-task"
    url.host = "item"
    url.queryItems = [
      URLQueryItem(
        name: "record",
        value: try JSONEncoder().encode(Meta(id: id, planned: v.planned, placement: v.placement,
            version: 2, folder: v.folder, estimate: v.estimate, rank: v.rank, completedAt: v.completedAt,
            timeZone: v.timeZone, state: v.state, deleted: v.deleted, wasCompleted: v.completed))
          .base64EncodedString())
    ]
    guard let link = url.url, link.absoluteString.utf8.count <= 1800 else { throw BridgeError.unreadable }
    r.url = link
    r.dueDateComponents = v.due.map {
      Calendar.current.dateComponents(
        v.allDay
          ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute, .second, .timeZone],
        from: $0)
    }
    r.isCompleted = v.deleted || v.completed
    if v.completed, let date = v.completedAt { r.completionDate = date }
    try store.save(r, commit: true)
    guard r.url == link else { throw BridgeError.unreadable }
  }
  private func localRecords(_ roots: [URL], cursor: Cursor) throws -> [UUID: [Local]] {
    let macOrder = prefs.stringArray(forKey: "board.priority") ?? []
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
        guard (raw["id"] as? String).flatMap(UUID.init(uuidString:)) == id,
              try file.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey]).ubiquitousItemHasUnresolvedConflicts != true
        else { throw TaskFileError.changed }
        let completed = raw["completed"] as? Bool == true
        let created = Date(timeIntervalSinceReferenceDate: raw["created"] as? Double ?? 0)
        let legacy = cursor.values[id]?.version == nil
        let phoneIndex = legacy ? legacyOrder.firstIndex(of: file.lastPathComponent) : nil
        let legacyIndex = macOrder.firstIndex(of: id.uuidString) ?? phoneIndex
        let estimate = raw["estimatedMinutes"] as? Int ?? (legacy ? legacyEstimates[file.lastPathComponent] : nil)
        let rank = TaskOrder.value(rank: raw["boardRank"] as? Double, created: created, legacyIndex: legacyIndex)
        let value = TaskMirror(
          title: title, due: due, allDay: due != nil && raw["allDay"] as? Bool == true,
          completed: completed, planned: raw["plannedDay"] as? String,
          placement: placement, deleted: raw["deleted"] as? Bool == true || raw["archivedAt"] != nil,
          version: 2, folder: raw["folder"] as? String ?? "", estimate: estimate,
          rank: rank, completedAt: completed ? (raw["completedAt"] as? Double).map {
            Date(timeIntervalSinceReferenceDate: $0.rounded(.down))
          } : nil, timeZone: raw["timeZone"] as? String, state: raw["state"] as? String ?? "Open"
        )
        let needsMigration = legacy && ((raw["estimatedMinutes"] == nil && estimate != nil)
          || (raw["boardRank"] == nil && legacyIndex != nil))
        all[id, default: []].append(Local(url: file, revision: revision, value: value, needsMigration: needsMigration))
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
      if raw["date"] != nil && v.due == nil { raw["repeatRule"] = "none" }
      raw["date"] = v.due?.timeIntervalSinceReferenceDate
      raw["allDay"] = v.allDay
      raw["plannedDay"] = v.planned
      raw["boardPlacement"] = try v.placement.map {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
      }
      if v.version == 2 {
        raw["folder"] = v.folder ?? ""
        raw["estimatedMinutes"] = v.estimate
        raw["boardRank"] = v.rank
        raw["timeZone"] = v.timeZone
        raw["state"] = v.state ?? "Open"
      }
      raw["completedAt"] = v.completed ? v.completedAt?.timeIntervalSinceReferenceDate : nil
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
        fail("This workspace is local. Open the workspace paired with your iPhone to sync.")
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
      guard enabled else { return }
      guard let rows else { throw BridgeError.unreadable }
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
        } else if r.url?.scheme == "lifeos-task" { throw BridgeError.unreadable }
      }
      let conflict = try reconcile(roots: roots, remote: remote.mapValues { $0.1 }, key: key) {
        id, desired in
        try push(desired, id: id, existing: remote[id]?.0, list: list)
      }
      for duplicate in duplicates { try store.remove(duplicate, commit: true) }
      if let conflict { fail(conflict); return }
      issue = nil
      lastSuccess = .now
      prefs.set(lastSuccess, forKey: "taskMirror.lastSuccess")
      status = "Reminders checked at " + Date.now.formatted(date: .omitted, time: .shortened)
    } catch { fail(error.localizedDescription) }
  }
  /// The local task files double as the offline queue. Advance each baseline only after both writes succeed.
  func reconcile(
    roots: [URL], remote: [UUID: TaskMirror], key: String, send: (UUID, TaskMirror) throws -> Void
  ) throws -> String? {
    guard let root = roots.first else { throw TaskFileError.invalidFolder }
    var cursor =
      try prefs.data(forKey: key).map { try JSONDecoder().decode(Cursor.self, from: $0) }
      ?? Cursor()
    var seen: Set<URL> = []
    let locals = try localRecords(roots.filter { seen.insert($0).inserted }, cursor: cursor)
    var pending: [Review] = []
    defer { reviews = pending.sorted { $0.local.title < $1.local.title } }
    for id in Set(locals.keys).union(remote.keys) {
      let copies = locals[id] ?? []
      let base = cursor.values[id]
      let received = remote[id]
      if received == nil && copies.allSatisfy({ $0.value.deleted }) { continue }
      var combined = received
      let choice = choices.removeValue(forKey: id)
      for copy in copies {
        let review = Review(id: id, local: copy.value, remote: received, key: key, copies: copies.map(\.value))
        if let (expected, action) = choice, expected == review {
          if action == .local { combined = copy.value }
          else if let received { combined = received.fillingLegacyFields(from: copy.value) }
          else { combined = copy.value; combined?.deleted = true }
          break
        }
        if received == nil, let base, !base.deleted, !copy.value.deleted {
          pending.append(review)
          combined = nil
          break
        }
        guard let other = combined else { combined = copy.value; continue }
        let prior = base.flatMap { $0.version == 2 ? $0 : nil }
        let incoming = other.fillingLegacyFields(from: prior ?? copy.value)
        if incoming == copy.value { combined = copy.value; continue }
        do {
          guard let base else { throw BridgeError.conflict(copy.value.title) }
          // During an upgrade the phone's old task files lack Mac-only metadata.
          // Prefer populated values over legacy defaults, and flag conflicting estimates.
          var baseline = base.fillingLegacyFields(from: copy.value)
          if base.version == nil, other.version != nil {
            baseline.folder = ""
            baseline.estimate = nil
            baseline.rank = copy.value.rank
            baseline.state = "Open"
            baseline.timeZone = nil
            baseline.completedAt = copy.value.completedAt
          }
          combined = try TaskMirror.merge(base: baseline, local: copy.value, remote: incoming)
        } catch {
          pending.append(review)
          combined = nil
          break
        }
      }
      guard let desired = combined else { continue }
      if copies.isEmpty && !desired.deleted { try apply(desired, id: id, old: nil, root: root) }
      for copy in copies where copy.value != desired || copy.needsMigration {
        try apply(desired, id: id, old: copy, root: root)
      }
      if desired != received { try send(id, desired) }
      if cursor.values[id] != desired {
        cursor.values[id] = desired
        prefs.set(try JSONEncoder().encode(cursor), forKey: key)
      }
    }
    guard !pending.isEmpty else { return nil }
    return "\(pending.count) task(s) need review in sync settings. Local changes are preserved."
  }

}

struct TaskSyncReview: View {
  @ObservedObject var bridge: TaskReminderBridge
  let refresh: () async -> Void
  var body: some View {
    if !bridge.enabled {
      Text("Update LifeOS on both devices before connecting. Older versions cannot read the new deletion and ordering details.").font(.caption)
    }
    ForEach(bridge.reviews) { review in
      VStack(alignment: .leading, spacing: 6) {
        Text(review.local.title).font(.headline)
        Text("This device · " + summary(review.local))
        if review.copies.count > 1 {
          Text("Both the linked folder and this phone will use your choice.")
        }
        Text(review.remote.map { "Reminders · " + summary($0) } ?? "Missing from Reminders. The local copy is still here.")
        HStack {
          Button("Keep local") { resolve(review, .local) }
          Button(review.remote == nil ? "Move to Trash" : "Use Reminders", role: .destructive) { resolve(review, .remote) }
        }
      }.font(.callout)
    }
  }
  private func summary(_ task: TaskMirror) -> String {
    if task.deleted { return "Deleted" }
    return [task.title, task.folder, task.estimate.map { "\($0) min" }, task.planned,
            task.due?.formatted(), task.completed ? "Done" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
  }
  private func resolve(_ review: TaskReminderBridge.Review, _ choice: TaskReminderBridge.Choice) {
    bridge.resolve(review, using: choice)
    Task { await refresh() }
  }
}
