import XCTest
@testable import LifeOS

final class UpcomingAgendaTests: XCTestCase {
    func testWindowIncludesOccurrencesAndEndsAtStartOfDayThirty() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let first = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 7)))
        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: first)! }
        let habit = Item(kind: .habit, title: "Morning walk", date: day(-4), repeatRule: .daily)
        let overnight = Item(kind: .event, title: "Overnight", date: day(-1), end: day(1))
        let final = Item(kind: .task, title: "Final day", date: day(30).addingTimeInterval(-1))
        let outside = Item(kind: .task, title: "Outside", date: day(30))
        let days = AgendaDay.nextMonth(from: first.addingTimeInterval(54000), items: [habit, overnight, final, outside], kind: nil, includeCompleted: true, calendar: cal)
        XCTAssertEqual(days.count, 30)
        XCTAssertEqual(days.filter { $0.items.contains(habit) }.count, 30)
        XCTAssertEqual(days.filter { $0.items.contains(overnight) }.map(\.date), [day(0)])
        XCTAssertTrue(try XCTUnwrap(days.last).items.contains(final))
        XCTAssertFalse(days.contains { $0.items.contains(outside) })
    }

    func testPlannedTaskHasSeparateDaysForWorkAndDeadline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 28)))
        let due = try XCTUnwrap(calendar.date(byAdding: .hour, value: 62, to: first))
        let plan = Item.dayKey(first, calendar: calendar)
        let task = Item(kind: .task, title: "Finish chapter", date: due, plannedDay: plan)
        let noDueDate = Item(kind: .task, title: "Read notes", plannedDay: plan)
        let days = AgendaDay.nextMonth(from: first, items: [task, noDueDate], kind: .task, includeCompleted: false, calendar: calendar)
        XCTAssertEqual(Set(days[0].items.map(\.id)), [task.id, noDueDate.id])
        XCTAssertEqual(days[2].items.map(\.id), [task.id])
        XCTAssertTrue(CalendarPlacement.on(first, items: [task, noDueDate], calendar: calendar).isEmpty)
        XCTAssertEqual(CalendarPlacement.on(due, items: [task], calendar: calendar).first?.minute, 14 * 60)
    }

    func testRecurringHabitKeepsDurationAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        let habit = Item(kind: .habit, title: "Walk", date: start, end: start.addingTimeInterval(3600), repeatRule: .daily)
        let block = try XCTUnwrap(CalendarPlacement.on(next, items: [habit], calendar: calendar).first)
        XCTAssertEqual(block.minute, 9 * 60)
        XCTAssertEqual(block.length, 60)
    }

    @MainActor func testHabitCheckOffUsesTheDisplayedDay() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let planner = Planner(demo: true, directory: folder, examples: false)
        let today = Calendar.current.startOfDay(for: .now)
        let next = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let habit = Item(kind: .habit, title: "Read", date: today, repeatRule: .daily)
        XCTAssertTrue(planner.save(habit, original: nil, destination: nil))
        planner.navigate(.upcoming)
        planner.toggle(try XCTUnwrap(planner.storedRecord(id: habit.id)), on: next)
        let days = AgendaDay.nextMonth(from: today, items: planner.active, kind: .habit, includeCompleted: false)
        XCTAssertEqual(days[0].items.map(\.id), [habit.id])
        XCTAssertTrue(days[1].items.isEmpty)
        XCTAssertEqual(days[2].items.map(\.id), [habit.id])
    }
}
