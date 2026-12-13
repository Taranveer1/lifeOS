import XCTest
@testable import LifeOS

final class TodayPlanningTests: XCTestCase {
    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor func testNextTaskCanBePlannedWithoutChangingItsTimedDeadline() throws {
        let folder = directory()
        let planner = Planner(demo: true, directory: folder, examples: false)
        let today = Calendar.current.startOfDay(for: .now)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let due = try XCTUnwrap(Calendar.current.date(bySettingHour: 15, minute: 30, second: 0, of: tomorrow))
        let next = Item(kind: .task, title: "Submit report", date: due, notificationMinutes: 30)
        for item in [Item(kind: .task, title: "Undated"),
                     Item(kind: .task, title: "Waiting", date: tomorrow, state: .waiting),
                     Item(kind: .task, title: "Finished", date: tomorrow, completed: true),
                     Item(kind: .task, title: "Later", date: due.addingTimeInterval(3600)),
                     next] {
            var prior = item
            prior.created = today.addingTimeInterval(-3600)
            XCTAssertTrue(planner.save(prior, original: nil, destination: nil))
        }
        planner.navigate(.today)
        XCTAssertTrue(planner.visible.isEmpty)
        XCTAssertEqual(planner.nextTaskToPlan(on: today)?.id, next.id)
        XCTAssertTrue(planner.planForToday(next))
        let row = try XCTUnwrap(planner.visible.first)
        XCTAssertEqual(planner.visible.map(\.id), [next.id])
        XCTAssertEqual(row.date, due)
        XCTAssertEqual(row.notificationMinutes, 30)
        XCTAssertTrue(row.isOnAgenda(on: tomorrow))
        XCTAssertFalse(row.happens(on: today))
        let reopened = Planner(demo: true, directory: folder, examples: false)
        XCTAssertEqual(reopened.visible.map(\.id), [next.id])
        XCTAssertTrue(reopened.removeFromToday(row))
        XCTAssertTrue(reopened.visible.isEmpty)
        XCTAssertTrue(reopened.undoEdit())
        XCTAssertEqual(reopened.visible.first?.date, due)
        XCTAssertEqual(reopened.visible.first?.id, next.id)
        reopened.day = tomorrow
        XCTAssertTrue(reopened.visible.contains { $0.id == row.id && $0.date == due })
    }

    @MainActor func testPlanIsLocalMetadataAcrossAppleRefreshAndRelaunch() async throws {
        let folder = directory()
        let apple = TestApple()
        let planner = Planner(demo: true, directory: folder, appleService: apple, appleServices: AppleService.allCases, examples: false)
        await planner.finishRefresh()
        let due = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 3, to: Date.now))
        let reminder = Item(kind: .task, title: "Pack", date: due)
        XCTAssertTrue(planner.save(reminder, original: nil, destination: planner.destination(for: .task)))
        await planner.finishRefresh()
        let originalNative = apple.records
        XCTAssertTrue(planner.planForToday(reminder))
        XCTAssertEqual(apple.records, originalNative)
        apple.records[0].title = "Pack overnight bag"
        let reopened = Planner(demo: true, directory: folder, appleService: apple, appleServices: AppleService.allCases, examples: false)
        await reopened.finishRefresh()
        XCTAssertEqual(reopened.visible.map(\.id), [reminder.id])
        XCTAssertEqual(reopened.visible.first?.title, "Pack overnight bag")
        XCTAssertEqual(reopened.visible.first?.date, due)
        XCTAssertEqual(reopened.visible.first?.plannedDay, Item.dayKey(.now))
    }

    @MainActor func testUndatedSuggestionFollowsFutureDeadlines() throws {
        let planner = Planner(demo: true, directory: directory(), examples: false)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: .now))
        let future = Item(kind: .task, title: "Due tomorrow", date: tomorrow)
        let undated = Item(kind: .task, title: "Inbox task", created: .distantPast)
        for item in [undated, future] { XCTAssertTrue(planner.save(item, original: nil, destination: nil)) }
        XCTAssertEqual(planner.nextTaskToPlan(on: .now)?.id, future.id)
        planner.toggle(try XCTUnwrap(planner.active.first { $0.id == future.id }))
        XCTAssertEqual(planner.nextTaskToPlan(on: .now)?.id, undated.id)
        XCTAssertTrue(planner.planForToday(undated))
        XCTAssertNil(planner.storedRecord(id: undated.id)?.date)
        XCTAssertNil(planner.nextTaskToPlan(on: .now))
    }

    @MainActor func testMostRecentlyAddedTaskWinsOnCaptureDayThenFallsBackToEarliestDeadline() throws {
        let planner = Planner(demo: true, directory: directory(), examples: false)
        let start = Calendar.current.startOfDay(for: .now)
        let earlierDue = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 10, to: start))
        let laterDue = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 2, to: start))
        let first = Item(kind: .task, title: "Earlier deadline", date: earlierDue, created: start)
        let newest = Item(kind: .task, title: "Finish chapter 1", date: laterDue, created: start.addingTimeInterval(60))
        for item in [newest, first] { XCTAssertTrue(planner.save(item, original: nil, destination: nil)) }
        XCTAssertEqual(planner.nextTaskToPlan(on: start)?.id, newest.id)
        let followingDay = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(planner.nextTaskToPlan(on: followingDay)?.id, first.id)
    }
}
