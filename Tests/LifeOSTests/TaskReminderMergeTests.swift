import XCTest

@testable import LifeOS

final class TaskReminderMergeTests: XCTestCase {
  private let base = TaskMirror(
    title: "Run", due: nil, allDay: false, completed: false, planned: nil, placement: .backlog,
    deleted: false)
  func testIndependentChangesAndReopening() throws {
    var phone = base
    var mac = base
    phone.completed = true
    mac.title = "Easy run"
    let merged = try TaskMirror.merge(base: base, local: phone, remote: mac)
    XCTAssertTrue(merged.completed)
    XCTAssertEqual(merged.title, mac.title)
    phone = merged
    phone.completed = false
    XCTAssertFalse(try TaskMirror.merge(base: merged, local: phone, remote: merged).completed)
  }
  func testConflictingRenameOrDeleteKeepsBothVersions() {
    var phone = base
    var mac = base
    phone.title = "Intervals"
    mac.title = "Long run"
    XCTAssertThrowsError(try TaskMirror.merge(base: base, local: phone, remote: mac))
    phone = base
    phone.deleted = true
    XCTAssertThrowsError(try TaskMirror.merge(base: base, local: phone, remote: mac))
  }
  func testPhoneEditsPreserveDesktopFieldsAndProduceReadableTombstone() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = try Workspace(root)
    var item = Item(kind: .task, title: "Swim")
    item.tags = ["training"]
    item.body = "Pool membership"
    item.estimatedMinutes = 45
    try workspace.write(item)
    let row = try XCTUnwrap(WorkspaceTaskFile.read(root).first)
    try WorkspaceTaskFile.edit(row, .details("Technique swim", .now, false))
    let changed = try XCTUnwrap(workspace.read().first)
    XCTAssertEqual(changed.title, "Technique swim")
    XCTAssertEqual(changed.tags, item.tags)
    XCTAssertEqual(changed.body, item.body)
    XCTAssertThrowsError(try WorkspaceTaskFile.edit(row, .delete))
    try WorkspaceTaskFile.edit(XCTUnwrap(WorkspaceTaskFile.read(root).first), .delete)
    XCTAssertTrue(try XCTUnwrap(workspace.read().first).deleted)
  }
}

extension TaskReminderMergeTests {
  @MainActor func testTwoDevicesOfflineRetryAndPreviouslyLinkedFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: folder)
      defaults.removePersistentDomain(forName: suite)
    }
    let mac = try Workspace(folder.appendingPathComponent("mac"))
    let phone = try Workspace(folder.appendingPathComponent("phone"))
    let bridge = TaskReminderBridge(defaults: defaults)
    var cloud = [UUID: TaskMirror]()
    func sync(_ roots: [URL], _ key: String) throws {
      let conflict = try bridge.reconcile(roots: roots, remote: cloud, key: key) { id, v in
        cloud[id] = v
      }
      XCTAssertNil(conflict)
    }
    let item = try mac.write(Item(kind: .task, title: "Ride"))
    try sync([mac.url], "mac")
    try sync([phone.url], "phone")
    var phoneTask = try XCTUnwrap(WorkspaceTaskFile.read(phone.url).first)
    try WorkspaceTaskFile.edit(phoneTask, .move(.today))
    var local = try XCTUnwrap(mac.read().first)
    local.title = "Long ride"
    try mac.write(local)
    try sync([mac.url], "mac")
    try sync([phone.url], "phone")
    try sync([mac.url], "mac")
    XCTAssertEqual(try mac.read().first?.plannedDay, PlanningLane.dayKey(.now))
    phoneTask = try XCTUnwrap(WorkspaceTaskFile.read(phone.url).first)
    XCTAssertEqual(phoneTask.title, "Long ride")
    try WorkspaceTaskFile.edit(phoneTask, .complete(true))
    XCTAssertThrowsError(
      try bridge.reconcile(roots: [phone.url], remote: cloud, key: "phone") { _, _ in
        throw TaskFileError.downloading
      })
    try sync([mac.url, phone.url], "phone")
    XCTAssertTrue(try XCTUnwrap(mac.read().first).completed)
    XCTAssertEqual(cloud.count, 1)
    try sync([mac.url], "mac")
    try WorkspaceTaskFile.edit(XCTUnwrap(WorkspaceTaskFile.read(phone.url).first), .delete)
    try sync([phone.url], "phone")
    try sync([mac.url], "mac")
    XCTAssertEqual(cloud[item.id]?.deleted, true)
    XCTAssertTrue(try XCTUnwrap(mac.read().first).deleted)
  }
}

extension TaskReminderMergeTests {
  @MainActor func testEmptyRemotePreservesLocalUntilReviewedAndExtendedFieldsRoundTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let mac = try Workspace(dir.appendingPathComponent("mac"))
    let phone = try Workspace(dir.appendingPathComponent("phone"))
    let bridge = TaskReminderBridge(defaults: defaults)
    var cloud: [UUID: TaskMirror] = [:]
    func sync(_ workspace: Workspace) throws -> String? {
      try bridge.reconcile(roots: [workspace.url], remote: cloud, key: workspace.url.lastPathComponent) { id, value in
        cloud[id] = value
      }
    }
    let item = try mac.write(Item(kind: .task, title: "Ride", body: "Private", estimatedMinutes: 45,
                                  boardRank: -5, folder: "Work"))
    XCTAssertNil(try sync(mac))
    XCTAssertNil(try sync(phone))
    let row = try XCTUnwrap(WorkspaceTaskFile.read(phone.url).first)
    XCTAssertEqual(row.folder, "Work")
    XCTAssertEqual(row.estimatedMinutes, 45)
    XCTAssertEqual(row.boardRank, -5)
    XCTAssertEqual(try phone.read().first?.body, "")
    let stamp = Date(timeIntervalSinceReferenceDate: 816000000)
    try WorkspaceTaskFile.edit(row, .complete(true), now: stamp)
    XCTAssertNil(try sync(phone))
    XCTAssertNil(try sync(mac))
    XCTAssertEqual(try mac.read().first?.completedAt, stamp)
    cloud.removeAll()
    XCTAssertNotNil(try sync(mac))
    XCTAssertFalse(try XCTUnwrap(mac.read().first).deleted)
    XCTAssertTrue(cloud.isEmpty)
    bridge.resolve(try XCTUnwrap(bridge.reviews.first), using: .local)
    XCTAssertNil(try sync(mac))
    XCTAssertEqual(cloud[item.id]?.title, "Ride")
    cloud.removeAll()
    XCTAssertNotNil(try sync(mac))
    bridge.resolve(try XCTUnwrap(bridge.reviews.first), using: .remote)
    XCTAssertNil(try sync(mac))
    XCTAssertEqual(try mac.read().first?.deleted, true)
    XCTAssertEqual(cloud[item.id]?.deleted, true)
  }

  func testCompoundEditWritesOnceAndRejectsStaleRevisionWithoutPartialChanges() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let workspace = try Workspace(dir)
    let saved = try workspace.write(Item(kind: .task, title: "Before", body: "Keep", folder: "Work", tags: ["test"]))
    let row = try XCTUnwrap(WorkspaceTaskFile.read(dir).first)
    let date = Date(timeIntervalSinceReferenceDate: 815000000)
    try WorkspaceTaskFile.edit(row, .save(title: " After ", date: date, allDay: false, lane: .today, estimate: 45))
    let item = try XCTUnwrap(workspace.read().first)
    XCTAssertEqual(item.revision, saved.revision + 1)
    XCTAssertEqual(item.title, "After")
    XCTAssertEqual(item.date, date)
    XCTAssertEqual(item.estimatedMinutes, 45)
    XCTAssertEqual(item.plannedDay, PlanningLane.dayKey(.now))
    XCTAssertEqual(item.tags, saved.tags)
    XCTAssertEqual(item.body, saved.body)
    XCTAssertThrowsError(try WorkspaceTaskFile.edit(row, .save(title: "Stale", date: nil, allDay: false, lane: .backlog, estimate: 10)))
    XCTAssertEqual(try workspace.read().first, item)
  }
}

extension TaskReminderMergeTests {
  @MainActor func testLegacyReminderCannotClearMetadataAndReviewExpiresOnEdit() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let workspace = try Workspace(root)
    let item = try workspace.write(Item(kind: .task, title: "Work", estimatedMinutes: 45, folder: "Personal"))
    let bridge = TaskReminderBridge(defaults: defaults)
    var remote = [UUID: TaskMirror]()
    func sync() throws -> String? {
      try bridge.reconcile(roots: [root], remote: remote, key: "bridge") { id, value in remote[id] = value }
    }
    XCTAssertNil(try sync())
    remote[item.id] = TaskMirror(title: "Renamed", due: nil, allDay: false, completed: false,
                                 planned: nil, placement: nil, deleted: false)
    XCTAssertNil(try sync())
    XCTAssertEqual(remote[item.id]?.estimate, 45)
    XCTAssertEqual(remote[item.id]?.folder, "Personal")
    XCTAssertEqual(try workspace.read().first?.title, "Renamed")
    remote = [:]
    XCTAssertNotNil(try sync())
    bridge.resolve(try XCTUnwrap(bridge.reviews.first), using: .remote)
    var changed = try XCTUnwrap(workspace.read().first)
    changed.title = "Another edit"
    try workspace.write(changed)
    XCTAssertNotNil(try sync())
    XCTAssertFalse(try XCTUnwrap(workspace.read().first).deleted)
  }
}

extension TaskReminderMergeTests {
  @MainActor func testLegacyOverridesPersistAcrossSyncAndDoNotReturnAfterClearing() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    defaults.set("test", forKey: "taskMirror.list")
    defaults.set(true, forKey: "taskMirror.enabled")
    XCTAssertFalse(TaskReminderBridge(defaults: defaults).enabled)
    defaults.set(2, forKey: "taskMirror.format")
    XCTAssertTrue(TaskReminderBridge(defaults: defaults).enabled)
    let workspace = try Workspace(root)
    let item = try workspace.write(Item(kind: .task, title: "Ride"))
    let bridge = TaskReminderBridge(defaults: defaults)
    let name = item.id.uuidString + ".json"
    bridge.legacyOrder = [name]
    bridge.legacyEstimates = [name: 40]
    XCTAssertEqual(bridge.remainingLegacyEstimates()[name], 40)
    var remote = [UUID: TaskMirror]()
    func sync() throws -> String? {
      try bridge.reconcile(roots: [root], remote: remote, key: "taskMirror.state.test") { id, value in remote[id] = value }
    }
    XCTAssertNil(try sync())
    let migrated = try XCTUnwrap(workspace.read().first)
    XCTAssertEqual(migrated.estimatedMinutes, 40)
    XCTAssertEqual(migrated.boardRank, -1_000_000)
    XCTAssertNil(try sync())
    XCTAssertEqual(try workspace.read().first?.revision, migrated.revision)
    XCTAssertEqual(remote[item.id]?.estimate, 40)
    remote[item.id]?.estimate = nil
    XCTAssertNil(try sync())
    XCTAssertNil(try workspace.read().first?.estimatedMinutes)
    XCTAssertNil(bridge.remainingLegacyEstimates()[name])
  }
}
