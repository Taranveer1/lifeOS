import XCTest
@testable import LifeOS

@MainActor private final class PublicationFixture: TestApple, CalendarPublicationStore {
    var entries: [String: PlannerCalendarEntry] = [:]
    var failOn: PlannerCalendarEntry.Role?
    var onPublish: ((PlannerCalendarEntry) -> Void)?
    var onRemove: ((String) -> Void)?

    func publicationTarget(knownID: String?, destination: String?, entries: [PlannerCalendarEntry]) throws -> SourceList {
        XCTAssertTrue(knownID == nil || knownID == "owned")
        return SourceList(id: "owned", title: "LifeOS Planner", account: "Test", writable: true)
    }
    func publish(_ entry: PlannerCalendarEntry, to calendar: String, previous: CalendarPublicationLink?) throws -> (CalendarPublicationLink, CalendarPublicationChange) {
        guard entry.role != failOn else { throw PlannerError.message("Account offline") }
        let key = entry.marker.absoluteString
        let old = entries.updateValue(entry, forKey: key)
        onPublish?(entry)
        let id = previous?.identifier ?? UUID().uuidString
        return (CalendarPublicationLink(itemID: entry.itemID, identifier: id, start: entry.start, reminderList: entry.reminderList),
                old == nil ? .created : old == entry ? .unchanged : .updated)
    }
    func unpublish(marker: String, link: CalendarPublicationLink, calendar: String) throws -> Bool {
        let removed = entries.removeValue(forKey: marker) != nil
        if removed { onRemove?(marker) }
        return removed
    }
}

final class CalendarPublicationTests: XCTestCase {
    func testLocalDaysDeadlinesAndHabitSeries() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 8)))
        var task = Item(kind: .task, title: "Chapter one", date: start, estimatedMinutes: 120, plannedDay: "2027-03-15")
        let values = PlannerCalendarEntry.from(task, calendar: cal)
        XCTAssertEqual(values.map(\.role), [.deadline, .planned])
        XCTAssertEqual(values[0].end.timeIntervalSince(values[0].start), 60)
        XCTAssertTrue(values.allSatisfy(\.free))
        XCTAssertTrue(values[1].allDay)
        XCTAssertEqual(cal.component(.hour, from: values[1].start), 0)
        XCTAssertTrue(values.allSatisfy { PlannerCalendarEntry.owns($0.marker) })
        XCTAssertFalse(PlannerCalendarEntry.owns(URL(string: "lifeos://item/" + task.id.uuidString)))
        task.plannedDay = Item.dayKey(start, calendar: cal)
        XCTAssertEqual(PlannerCalendarEntry.from(task, calendar: cal).map(\.role), [.deadline])
        task.completed = true
        XCTAssertEqual(PlannerCalendarEntry.from(task, calendar: cal), [])
        var habit = Item(kind: .habit, title: "Morning practice", date: start, timeZone: cal.timeZone.identifier, habitDays: ["2027-03-14"])
        let series = try XCTUnwrap(PlannerCalendarEntry.from(habit, calendar: cal).first)
        XCTAssertEqual(series.repeatRule, .daily)
        XCTAssertEqual(series.timeZone, cal.timeZone.identifier)
        XCTAssertEqual(series.start, start)
        habit.allDay = true
        let allDay = try XCTUnwrap(PlannerCalendarEntry.from(habit, calendar: cal).first)
        XCTAssertEqual(allDay.end.timeIntervalSince(allDay.start), 23 * 3600)
        habit.repeatRule = .weekly
        XCTAssertEqual(PlannerCalendarEntry.from(habit, calendar: cal).first?.repeatRule, .weekly)
        var event = Item(kind: .event, title: "Focus", date: start, end: start.addingTimeInterval(3600))
        XCTAssertEqual(PlannerCalendarEntry.from(event).first?.role, .event)
        event.apple = AppleRef(identifier: "native", external: "id", calendarID: "existing")
        XCTAssertTrue(PlannerCalendarEntry.from(event).isEmpty)
    }

    @MainActor func testPlannerPublishesExistingAndEditedItemsFromTheNormalUIActions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = try Workspace(directory)
        let event = try workspace.write(Item(kind: .event, title: "Walk", date: .now))
        let native = Item(kind: .task, title: "Read", date: .now, apple: AppleRef(identifier: "native", external: "uid", calendarID: "reminders"))
        let apple = PublicationFixture()
        apple.records = [native]
        let planner = Planner(demo: true, directory: directory, appleService: apple, appleServices: AppleService.allCases, examples: false)
        await planner.finishRefresh()
        XCTAssertTrue(apple.entries.isEmpty)
        let backfill = expectation(description: "Publish existing event and task")
        backfill.expectedFulfillmentCount = 2
        apple.onPublish = { _ in backfill.fulfill() }
        planner.setCalendarPlanSyncEnabled(true)
        await fulfillment(of: [backfill], timeout: 5)
        let planned = expectation(description: "Publish planned day after planning in LifeOS")
        apple.onPublish = { if $0.role == .planned { planned.fulfill() } }
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Date.now))
        XCTAssertTrue(planner.setPlannedDay(Item.dayKey(tomorrow), for: native.id))
        await fulfillment(of: [planned], timeout: 5)
        apple.onPublish = nil
        let completed = expectation(description: "Withdraw completed task but retain local event")
        completed.expectedFulfillmentCount = 2
        apple.onRemove = { _ in completed.fulfill() }
        planner.toggle(try XCTUnwrap(planner.active.first { $0.id == native.id }), selectSaved: false)
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertEqual(apple.entries.values.map(\.itemID), [event.id])
        planner.setCalendarPlanSyncEnabled(false)
        XCTAssertTrue(planner.remove(event))
        XCTAssertEqual(planner.calendarPlanSyncStatus, "Paused")
        XCTAssertThrowsError(try planner.syncPlannerCalendarNow())
        XCTAssertEqual(apple.entries.count, 1)
    }

    @MainActor func testRetryEditsCompletionAndUnavailableSources() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PublicationFixture()
        let file = directory.appendingPathComponent("index.json")
        let publisher = CalendarPublication(store: store, indexURL: file)
        var task = Item(kind: .task, title: "Review", date: .now, apple: AppleRef(identifier: "id", external: "uid", calendarID: "reminders"))
        var habit = Item(kind: .habit, title: "Walk", date: .now, repeatRule: .daily)
        store.failOn = .habit
        XCTAssertThrowsError(try publisher.reconcile(items: [task, habit], confirmedReminderLists: ["reminders"], destination: nil))
        XCTAssertEqual(store.entries.count, 1)
        store.failOn = nil
        let relaunched = CalendarPublication(store: store, indexURL: file)
        let recovered = try relaunched.reconcile(items: [task, habit], confirmedReminderLists: ["reminders"], destination: nil)
        XCTAssertEqual(recovered.created, 1)
        XCTAssertEqual(recovered.unchanged, 1)
        task.title = "Finish review"
        task.date = Date(timeIntervalSince1970: 1750000000)
        habit.repeatRule = .weekly
        let edited = try relaunched.reconcile(items: [task, habit], confirmedReminderLists: ["reminders"], destination: nil)
        XCTAssertEqual(edited.updated, 2)
        XCTAssertEqual(store.entries.count, 2)
        let unavailable = try relaunched.reconcile(items: [], confirmedReminderLists: [], destination: nil)
        XCTAssertEqual(unavailable.removed, 0)
        habit.deleted = true
        let deleted = try relaunched.reconcile(items: [habit], confirmedReminderLists: ["reminders"], destination: nil)
        XCTAssertEqual(deleted.removed, 2)
        _ = try relaunched.reconcile(items: [task], confirmedReminderLists: ["reminders"], destination: nil)
        task.completed = true
        XCTAssertEqual(try relaunched.reconcile(items: [task], confirmedReminderLists: [], destination: nil).removed, 1)
        XCTAssertTrue(store.entries.isEmpty)
    }
}
