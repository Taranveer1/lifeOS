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
        cloud[id] = v.deleted ? nil : v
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
    XCTAssertNil(cloud[item.id])
    XCTAssertTrue(try XCTUnwrap(mac.read().first).deleted)
  }
}
