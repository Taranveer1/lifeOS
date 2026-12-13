import XCTest
@testable import LifeOS

final class DailyWorkflowTests: XCTestCase {
    @MainActor func testInboxCaptureThroughSearchTrashUndoAndRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let now = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 11)))
        _ = try planner.addInboxTask("Review brief on Friday at 3:15 pm #Work #Work", now: now)
        planner.navigate(.inbox)
        let item = try XCTUnwrap(planner.visible.first)
        XCTAssertEqual(item.title, "Review brief")
        XCTAssertEqual(item.tags, ["Work"])
        let date = try XCTUnwrap(item.date)
        XCTAssertEqual(Calendar.current.dateComponents([.day, .hour, .minute], from: date), DateComponents(day: 27, hour: 15, minute: 15))
        XCTAssertFalse(item.allDay)
        planner.openRail(.inbox)
        planner.select(item.id)
        planner.closeDetails()
        XCTAssertEqual(planner.rail, .inbox)
        _ = try planner.addInboxTask("Pick up package", now: now)
        XCTAssertNil(planner.active.first(where: { $0.title == "Pick up package" })?.date)
        planner.search = "Work"
        planner.saveView(name: "Work inbox")
        XCTAssertEqual(planner.visible.map(\.id), [item.id])
        XCTAssertTrue(planner.remove(item))
        XCTAssertTrue(planner.visible.isEmpty)
        planner.navigate(.trash)
        XCTAssertEqual(planner.visible.map(\.id), [item.id])
        XCTAssertTrue(planner.undoEdit())
        XCTAssertTrue(planner.visible.isEmpty)
        let restored = try XCTUnwrap(planner.storedRecord(id: item.id))
        XCTAssertTrue(planner.remove(restored))
        XCTAssertTrue(planner.remove(try XCTUnwrap(planner.storedRecord(id: item.id))))
        XCTAssertTrue(planner.undoEdit())
        XCTAssertTrue(planner.undoEdit())
        let reopened = Planner(demo: true, directory: directory, examples: false)
        reopened.navigate(.saved(try XCTUnwrap(reopened.savedViews.first?.id)))
        XCTAssertEqual(reopened.visible.map(\.id), [item.id])
    }

    @MainActor func testUndoRespectsChangesInAnotherWindow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let planner = Planner(demo: true, directory: dir, examples: false)
        _ = try planner.addInboxTask("First title")
        var newer = try XCTUnwrap(planner.active.first)
        newer.title = "Edited on another Mac"
        try Workspace(dir).write(newer)
        planner.reloadDisk()
        XCTAssertFalse(planner.undoEdit())
        XCTAssertEqual(planner.active.first?.title, newer.title)
    }

    func testClockBoundariesAndLiteralText() {
        let cal = Calendar.current
        for (token, hour) in [("12am", 0), ("12 PM", 12), ("@23:30", 23)] {
            let result = CaptureParser.parse("Call Pat tomorrow at " + token)
            XCTAssertEqual(result.title, "Call Pat")
            XCTAssertEqual(result.date.map { cal.component(.hour, from: $0) }, hour)
        }
        XCTAssertEqual(CaptureParser.parse("Finish Friday report").title, "Finish Friday report")
        XCTAssertEqual(CaptureParser.parse("Order 25:99").title, "Order 25:99")
    }
}

extension DailyWorkflowTests {
    func testCalendarLanesAndRecurringHabitTime() throws {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: .now)
        func time(_ minutes: Int) -> Date { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)! }
        let long = Item(kind: .event, title: "Conference", date: time(540), end: time(720))
        let first = Item(kind: .event, title: "Call", date: time(555), end: time(600))
        let second = Item(kind: .event, title: "Lunch", date: time(650), end: time(690))
        let habit = Item(kind: .habit, title: "Practice", date: calendar.date(byAdding: .day, value: -1, to: time(960)), repeatRule: .daily)
        let result = CalendarPlacement.on(day, items: [long, second, first, habit])
        XCTAssertEqual(result.map(\.lane), [0, 1, 1, 0])
        XCTAssertEqual(result.map(\.lanes), [2, 2, 2, 1])
        XCTAssertEqual(result.last?.minute, 960)
    }
}

extension DailyWorkflowTests {
    @MainActor func testUndoReservedBlockLeavesTaskInInbox() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        _ = try planner.addInboxTask("Prepare slides")
        let task = try XCTUnwrap(planner.active.first)
        let day = Calendar.current.date(byAdding: .day, value: 1, to: Date.now)!
        let slot = try XCTUnwrap(FreeTime.slots(on: day, minutes: 45, now: .now, deadline: nil, events: [], excluding: nil).first)
        try await planner.book(ScheduleRequest(taskID: task.id), slot: slot, allowAfterDue: false)
        let block = try XCTUnwrap(planner.upcomingBlock(for: task.id))
        XCTAssertTrue(planner.undoEdit(), planner.message ?? "Undo failed")
        XCTAssertNil(planner.upcomingBlock(for: task.id))
        XCTAssertEqual(planner.storedRecord(id: block.id)?.deleted, true)
        XCTAssertTrue(planner.isInInbox(task))
    }
}

extension DailyWorkflowTests {
    @MainActor func testDropMoveAndTargetedUndoAcrossUnrelatedCapture() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let day = Calendar.current.startOfDay(for: Date.now.addingTimeInterval(172800))
        let task = Item(kind: .task, title: "Confirm venue", date: day.addingTimeInterval(64800), estimatedMinutes: 10)
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        let ten = day.addingTimeInterval(36000)
        await planner.dropOnCalendar(task, at: ten, month: true)
        XCTAssertEqual(planner.scheduling?.duration, 10)
        XCTAssertNil(planner.upcomingBlock(for: task.id))
        planner.scheduling = nil
        await planner.dropOnCalendar(task, at: ten, month: false)
        let booked = try XCTUnwrap(planner.bookingReceipt)
        XCTAssertEqual(booked.end, ten.addingTimeInterval(600))
        XCTAssertTrue(planner.queueGroups(on: day).isEmpty)
        try planner.setEstimate(90, for: task.id)
        await planner.dropOnCalendar(booked, at: ten.addingTimeInterval(3600), month: false)
        let moved = try XCTUnwrap(planner.bookingReceipt)
        XCTAssertEqual(moved.id, booked.id)
        XCTAssertEqual(moved.end, ten.addingTimeInterval(4200))
        _ = try planner.addInboxTask("An unrelated task")
        XCTAssertTrue(planner.undoBooking(moved))
        XCTAssertEqual(planner.upcomingBlock(for: task.id)?.date, ten)
        XCTAssertTrue(planner.undoBooking(booked))
        XCTAssertNil(planner.upcomingBlock(for: task.id))
        XCTAssertEqual(planner.storedRecord(id: task.id)?.date, task.date)
        XCTAssertEqual(planner.active.filter { $0.title == "An unrelated task" }.count, 1)
        XCTAssertTrue(planner.queueGroups(on: day).flatMap(\.items).contains { $0.id == task.id })
    }

    @MainActor func testRejectedDropsOpenFindTimeWithoutChangingRecords() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let day = Calendar.current.startOfDay(for: Date.now.addingTimeInterval(172800))
        let noon = day.addingTimeInterval(43200)
        let task = Item(kind: .task, title: "Prepare", date: noon)
        let meeting = Item(kind: .event, title: "Busy", date: day, end: day.addingTimeInterval(3600))
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        XCTAssertTrue(planner.save(meeting, original: nil, destination: nil))
        for start in [day, noon, day.addingTimeInterval(-345600)] {
            await planner.dropOnCalendar(task, at: start, month: false)
            XCTAssertEqual(planner.scheduling?.suggestedStart, start)
            XCTAssertEqual(planner.scheduling?.duration, 45)
            XCTAssertNotNil(planner.scheduling?.issue)
            XCTAssertNil(planner.upcomingBlock(for: task.id))
        }
    }
}

private final class BookingCalendar: TestApple {
    var writable = false
    var failSave = false
    var afterSave: ((Item) throws -> Void)?

    override func lists(_ service: AppleService) -> [SourceList] {
        super.lists(service).map { SourceList(id: $0.id, title: $0.title, account: $0.account, writable: writable) }
    }

    override func save(_ edit: Item, previous: Item?, destination: String) throws -> Item {
        if failSave { throw PlannerError.message("Calendar declined the save.") }
        let saved = try super.save(edit, previous: previous, destination: destination)
        try afterSave?(saved)
        return saved
    }
}

extension DailyWorkflowTests {
    @MainActor func testBookingCanRecoverFromReadOnlyDestinationAndFailedSave() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = BookingCalendar()
        let planner = Planner(demo: true, directory: directory, appleService: service, appleServices: AppleService.allCases, examples: false)
        await planner.connect(.calendar)
        await planner.finishRefresh()
        let task = Item(kind: .task, title: "Schedule me")
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        let start = Calendar.current.startOfDay(for: Date.now.addingTimeInterval(172800))
        await planner.dropOnCalendar(task, at: start, month: false)
        XCTAssertEqual(planner.scheduling?.taskID, task.id)
        XCTAssertFalse(planner.canBook(into: "events"))
        XCTAssertTrue(service.records.isEmpty)
        service.writable = true
        service.failSave = true
        await planner.dropOnCalendar(task, at: start, month: false)
        XCTAssertEqual(planner.scheduling?.issue, "Calendar declined the save.")
        XCTAssertNil(planner.bookingReceipt)
        XCTAssertTrue(service.records.isEmpty)
        service.failSave = false
        // A concurrent workspace write can fail after Calendar has accepted the event.
        service.afterSave = { saved in
            var race = Item(id: saved.id, kind: .note, title: "Concurrent workspace note")
            race.body = "Keep this change"
            try planner.workspace?.write(race)
        }
        await planner.dropOnCalendar(task, at: start, month: false)
        XCTAssertTrue(service.records.isEmpty)
        XCTAssertNil(planner.bookingReceipt)
        XCTAssertTrue(planner.active.contains { $0.title == "Concurrent workspace note" })
        service.afterSave = nil
        let request = try XCTUnwrap(planner.scheduling)
        let saved = try await planner.book(request, slot: DateInterval(start: start, duration: 2700), allowAfterDue: false)
        XCTAssertEqual(saved.workBlockFor, task.id)
        XCTAssertEqual(service.records.count, 1)
    }
}
