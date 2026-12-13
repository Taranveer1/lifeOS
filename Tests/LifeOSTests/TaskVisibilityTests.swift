import XCTest
@testable import LifeOS

final class TaskVisibilityTests: XCTestCase {
    @MainActor private func makePlanner(apple: TestApple? = nil) -> Planner {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return Planner(demo: true, directory: url, appleService: apple, appleServices: AppleService.allCases, examples: false)
    }

    @MainActor func testNewReminderStaysVisibleDuringDelayedListRefresh() async throws {
        let apple = TestApple()
        let planner = makePlanner(apple: apple)
        await planner.finishRefresh()
        planner.navigate(.tasks)
        apple.hideRemindersFromList = true
        let item = Item(kind: .task, title: "Pick up apples")
        XCTAssertTrue(planner.save(item, original: nil, destination: planner.destination(for: .task)))
        XCTAssertEqual(planner.visible.map(\.id), [item.id])
        XCTAssertEqual(planner.lastCreatedTaskID, item.id)
        await planner.finishRefresh()
        XCTAssertEqual(planner.visible.map(\.id), [item.id])

        planner.toggleSource("reminders", service: .reminders)
        await planner.finishRefresh()
        XCTAssertTrue(planner.visible.isEmpty)
        planner.toggleSource("reminders", service: .reminders)
        await planner.finishRefresh()
        XCTAssertEqual(planner.visible.map(\.id), [item.id])

        apple.hideRemindersFromList = false
        apple.records[0].title = "Buy fresh apples"
        planner.refresh()
        await planner.finishRefresh()
        XCTAssertEqual(planner.visible.map(\.title), ["Buy fresh apples"])
        XCTAssertEqual(planner.visible.map(\.id), [item.id])
        apple.records.removeAll()
        planner.refresh()
        await planner.finishRefresh()
        XCTAssertTrue(planner.visible.isEmpty)
    }

    @MainActor func testCheckboxUpdatesOnlyCompletionWhenItsRowHasAnOlderRevision() throws {
        let planner = makePlanner()
        let task = Item(kind: .task, title: "Buy apples")
        XCTAssertTrue(planner.save(task, original: nil, destination: nil, selectSaved: false))
        let row = try XCTUnwrap(planner.storedRecord(id: task.id))
        var edited = row
        edited.body = "Choose two green apples"
        XCTAssertTrue(planner.save(edited, original: row, destination: nil, selectSaved: false))
        planner.toggle(row, selectSaved: false)
        let completed = try XCTUnwrap(planner.storedRecord(id: task.id))
        XCTAssertTrue(completed.completed)
        XCTAssertEqual(completed.body, edited.body)
        planner.toggle(row, selectSaved: false)
        XCTAssertEqual(planner.storedRecord(id: task.id)?.revision, completed.revision)
        XCTAssertNil(planner.selection)
        XCTAssertNil(planner.message)
        planner.toggle(completed, selectSaved: false)
        XCTAssertEqual(planner.storedRecord(id: task.id)?.completed, false)
    }

    @MainActor func testLocalSavePublishesCommittedRecordWithoutChangingFilters() throws {
        let planner = makePlanner()
        planner.navigate(.tasks)
        let task = Item(kind: .task, title: "Buy apples")
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        XCTAssertEqual(planner.visible.map(\.id), [task.id])
        XCTAssertEqual(planner.lastCreatedTaskID, task.id)
        XCTAssertEqual(planner.visible.first, try planner.workspace?.read().first)

        planner.search = "oranges"
        let hidden = Item(kind: .task, title: "Book tickets")
        XCTAssertTrue(planner.save(hidden, original: nil, destination: nil))
        XCTAssertEqual(planner.search, "oranges")
        XCTAssertTrue(planner.visible.isEmpty)
        XCTAssertEqual(planner.lastCreatedTaskID, hidden.id)
        XCTAssertTrue(planner.save(Item(kind: .task, title: "Independent capture"), original: nil, destination: nil, selectSaved: false))
        XCTAssertEqual(planner.lastCreatedTaskID, hidden.id)
        XCTAssertFalse(planner.save(Item(kind: .task, title: " "), original: nil, destination: nil))
        XCTAssertEqual(planner.lastCreatedTaskID, hidden.id)
    }

    @MainActor func testTasksCreationDefaultsToTodayAndRespectsExplicitUnscheduling() throws {
        let planner = makePlanner()
        planner.navigate(.tasks)
        planner.prepareCapture(.task, input: "Plan tonight")
        planner.finishCapture()
        let today = try XCTUnwrap(planner.editor?.item)
        XCTAssertEqual(today.date, Calendar.current.startOfDay(for: .now))
        XCTAssertTrue(today.allDay)
        XCTAssertTrue(planner.save(today, original: nil, destination: nil))
        planner.createOnPage()
        var undated = try XCTUnwrap(planner.editor?.item)
        undated.title = "Someday"
        undated.date = nil
        XCTAssertTrue(planner.save(undated, original: nil, destination: nil))
        planner.prepareCapture(.task, input: "Call tomorrow @09:30")
        planner.finishCapture()
        let scheduled = try XCTUnwrap(planner.editor?.item)
        XCTAssertTrue(Calendar.current.isDateInTomorrow(try XCTUnwrap(scheduled.date)))
        XCTAssertFalse(scheduled.allDay)
        planner.navigate(.today)
        XCTAssertEqual(planner.visible.map(\.id), [today.id])
        planner.day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: .now))
        XCTAssertTrue(planner.visible.isEmpty)
        planner.navigate(.today)
        XCTAssertTrue(Calendar.current.isDateInToday(planner.day))
        XCTAssertEqual(planner.visible.map(\.id), [today.id])
        planner.navigate(.inbox)
        planner.createOnPage()
        XCTAssertNil(planner.editor?.item.date)
    }
}
