import XCTest
@testable import LifeOS

final class TopBarTaskTests: XCTestCase {
    @MainActor func testManualTaskSurvivesRelaunchAndUnpinning() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let task = Item(kind: .task, title: "Draft outline")
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        planner.toggleTopBarTask(task)
        XCTAssertEqual(planner.topBarTaskID, task.id)
        XCTAssertNil(planner.focus.log.session)

        let reopened = Planner(demo: true, directory: directory, examples: false)
        XCTAssertEqual(reopened.topBarTaskID, task.id)
        let current = try XCTUnwrap(reopened.storedRecord(id: task.id))
        reopened.toggleTopBarTask(current)
        let afterRemoval = Planner(demo: true, directory: directory, examples: false)
        XCTAssertNil(afterRemoval.topBarTaskID)
    }

    @MainActor func testOnlyAnExistingOpenTaskCanBePinned() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let task = Item(kind: .task, title: "Buy coffee")
        planner.toggleTopBarTask(task)
        XCTAssertNil(planner.topBarTaskID)
        let note = Item(kind: .note, title: "Shopping notes")
        XCTAssertTrue(planner.save(note, original: nil, destination: nil))
        planner.toggleTopBarTask(note)
        XCTAssertNil(planner.topBarTaskID)
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        planner.toggleTopBarTask(task)
        planner.toggle(task)
        XCTAssertNil(planner.topBarTaskID)
        planner.toggleTopBarTask(task)
        XCTAssertNil(planner.topBarTaskID, "A stale open row cannot pin its completed task")

        let completed = try XCTUnwrap(planner.storedRecord(id: task.id))
        planner.toggle(completed)
        let open = try XCTUnwrap(planner.storedRecord(id: task.id))
        planner.toggleTopBarTask(open)
        XCTAssertTrue(planner.remove(open))
        XCTAssertNil(planner.topBarTaskID)
        planner.toggleTopBarTask(open)
        XCTAssertNil(planner.topBarTaskID, "A stale row cannot pin a trashed task")
    }

    func testTaskResolutionThroughFocusPauseBreakAndEnd() throws {
        let pin = Item(kind: .task, title: "Plan groceries")
        var task = Item(kind: .task, title: "Draft outline")
        var session = FocusSession(taskID: task.id, title: task.title, phase: .focus, duration: 1500, remaining: 1500, deadline: .now)
        task.title = "Draft launch outline"

        func presented(_ session: FocusSession?) -> TopBarTask? {
            TopBarTask.resolve(session: session, pinnedID: pin.id, items: [pin, task])
        }
        let idle = try XCTUnwrap(presented(nil))
        XCTAssertEqual(idle.id, pin.id)
        XCTAssertFalse(idle.isTimed)
        let active = try XCTUnwrap(presented(session))
        XCTAssertEqual(active.id, task.id)
        XCTAssertEqual(active.title, task.title)
        XCTAssertTrue(active.isTimed)
        session.deadline = nil
        XCTAssertEqual(presented(session)?.id, task.id)
        XCTAssertEqual(TopBarTask.resolve(session: session, pinnedID: pin.id, items: [pin])?.title, session.title)
        task.completed = true
        XCTAssertNil(presented(session))
        task.completed = false
        task.deleted = true
        XCTAssertNil(presented(session))
        task.deleted = false
        session.phase = .shortBreak
        XCTAssertNil(presented(session))
        session.phase = .longBreak
        XCTAssertNil(presented(session))
        session.phase = .focus
        session.taskID = nil
        XCTAssertNil(presented(session))
        XCTAssertEqual(presented(nil)?.id, pin.id)
    }
}
