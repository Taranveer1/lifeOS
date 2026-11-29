import Foundation
import XCTest
@testable import LifeOS

final class AssistantReplyTests: XCTestCase {
    func testWeeklyReplyKeepsHeadingsEmphasisListsAndTableCells() throws {
        let reply = AssistantReply("""
        # Your week

        Start with **chapter 1**.

        - Review notes
        - Practice

        ## Schedule

        | Day | Habit | Work |
        |---|---|---|
        | Sunday | Evening session | Read **chapter 1** |
        | Monday | | Review |

        1. Pack
        2. Leave
        """)
        XCTAssertEqual(reply.blocks.count, 8)
        guard case let .heading(level, title) = reply.blocks[0],
              case let .paragraph(intro) = reply.blocks[1],
              case let .listItem(marker, _, _) = reply.blocks[2],
              case let .table(table) = reply.blocks[5],
              case let .listItem(number, _, _) = reply.blocks[7] else { return XCTFail("Missing rich response blocks") }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(String(title.characters), "Your week")
        XCTAssertEqual(String(intro.characters), "Start with chapter 1.")
        XCTAssertTrue(intro.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertEqual(marker, "•")
        XCTAssertEqual(number, "2.")
        XCTAssertEqual(table.headers.map { String($0.characters) }, ["Day", "Habit", "Work"])
        XCTAssertEqual(table.rows.map { $0.map { String($0.characters) } }, [["Sunday", "Evening session", "Read chapter 1"], ["Monday", "", "Review"]])
    }

    func testWeekUsesLocalOffsetsRecurringHabitAndIndependentTaskDeadline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        func local(_ day: Int, _ hour: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
        }
        let habit = Item(kind: .habit, title: "Study", date: local(1, 18), repeatRule: .daily, habitDays: ["2026-03-07"])
        let task = Item(kind: .task, title: "Finish chapter", date: local(28, 14), estimatedMinutes: 120, plannedDay: "2026-03-07")
        let outside = Item(kind: .event, title: "Outside scope", date: local(28, 9))
        let context = try AssistantPlanningContext(items: [task, habit, outside], selection: nil, scope: "Week", now: local(7, 20), calendar: calendar)
        XCTAssertEqual(context.snapshot.firstDay, "2026-03-07")
        XCTAssertEqual(context.snapshot.lastDay, "2026-03-13")
        XCTAssertEqual(context.snapshot.localNow, "2026-03-07T20:00:00-08:00")
        XCTAssertEqual(context.snapshot.timeZone, "America/Los_Angeles")
        XCTAssertEqual(context.snapshot.matchingRecords, 2)
        let rule = try XCTUnwrap(context.snapshot.records.first { $0.id == habit.id })
        XCTAssertEqual(rule.recurrence, "daily")
        XCTAssertEqual(rule.occurrences?.count, 7)
        XCTAssertEqual(rule.occurrences?.first?.localStart, "2026-03-07T18:00:00-08:00")
        XCTAssertEqual(rule.occurrences?[1].localStart, "2026-03-08T18:00:00-07:00")
        XCTAssertEqual(rule.occurrences?.first?.completed, true)
        let chapter = try XCTUnwrap(context.snapshot.records.first { $0.id == task.id })
        XCTAssertEqual(chapter.due, "2026-03-28T14:00:00-07:00")
        XCTAssertEqual(chapter.plannedDay, "2026-03-07")
        XCTAssertFalse(context.json.contains(outside.title))
        XCTAssertThrowsError(try AssistantPlanningContext(items: [task], selection: nil, scope: "Selected item"))
    }

    @MainActor func testPlanDayAndSubtasksCanBeReviewedWithoutChangingDeadline() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let item = Item(kind: .task, title: "Read chapter", date: .now)
        XCTAssertTrue(planner.save(item, original: nil, destination: nil))
        planner.select(item.id)
        let chat = planner.chat
        chat.mode = "Suggest edits"
        chat.context = "Selected item"
        chat.query = "Plan this and break it down"
        await chat.ask(planner: planner, provider: .apple) { _, _ in
            """
            [{"action":"plan_task","itemID":"\(item.id.uuidString)","plannedDay":"2026-12-04"},
             {"action":"add_subtasks","itemID":"\(item.id.uuidString)","subtasks":["Read","Review"]}]
            """
        }
        XCTAssertEqual(chat.proposals.count, 2)
        XCTAssertNil(planner.storedRecord(id: item.id)?.plannedDay)
        for edit in chat.proposals { XCTAssertTrue(chat.apply(edit, planner: planner)) }
        let saved = try XCTUnwrap(planner.storedRecord(id: item.id))
        XCTAssertEqual(saved.plannedDay, "2026-12-04")
        XCTAssertEqual(saved.date, item.date)
        XCTAssertEqual(saved.subtasks.map(\.title), ["Read", "Review"])
    }

    @MainActor func testChangingSelectionExcludesOldConversationAndRejectsOutOfScopeBatch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let first = Item(kind: .task, title: "First selection")
        let second = Item(kind: .task, title: "Second selection")
        for item in [first, second] { XCTAssertTrue(planner.save(item, original: nil, destination: nil)) }
        let chat = planner.chat
        chat.context = "Selected item"
        planner.select(first.id)
        chat.query = "Summarize"
        await chat.ask(planner: planner, provider: .apple) { prompt, _ in
            XCTAssertTrue(prompt.contains(first.title))
            XCTAssertFalse(prompt.contains(second.title))
            return "First private answer"
        }
        planner.select(second.id)
        chat.mode = "Agent"
        chat.query = "Complete"
        await chat.ask(planner: planner, provider: .apple) { prompt, _ in
            XCTAssertTrue(prompt.contains(second.title))
            XCTAssertFalse(prompt.contains(first.title))
            XCTAssertFalse(prompt.contains("First private answer"))
            return """
            [{"action":"complete_task","itemID":"\(second.id)"},{"action":"complete_task","itemID":"\(first.id)"}]
            """
        }
        XCTAssertTrue(chat.issue?.contains("outside this context") == true)
        XCTAssertTrue(chat.proposals.isEmpty)
        XCTAssertFalse(try XCTUnwrap(planner.storedRecord(id: second.id)).completed)
        chat.context = "None"
        chat.query = "Just chat"
        chat.mode = "Ask"
        await chat.ask(planner: planner, provider: .apple) { prompt, _ in
            XCTAssertFalse(prompt.contains(second.title))
            XCTAssertFalse(prompt.contains("First private answer"))
            return "Okay"
        }
    }

    @MainActor func testIncompleteReplyCanContinueButTruncatedOrMalformedEditsCannotApply() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let chat = planner.chat
        chat.context = "None"
        chat.query = "Plan"
        await chat.ask(planner: planner, provider: .apple) { _, _ in throw IncompleteAssistantReply(text: "## Monday\n\nRead") }
        XCTAssertTrue(chat.issue?.contains("reply limit") == true)
        XCTAssertEqual(chat.messages.last?.text, "## Monday\n\nRead")
        chat.query = "Continue"
        await chat.ask(planner: planner, provider: .apple) { prompt, _ in
            XCTAssertTrue(prompt.contains("Monday"))
            return "## Tuesday"
        }
        chat.mode = "Agent"
        chat.query = "Save"
        await chat.ask(planner: planner, provider: .apple) { _, _ in
            throw IncompleteAssistantReply(text: #"[{"action":"create_note","title":"Draft"}]"#)
        }
        XCTAssertEqual(chat.query, "Save")
        XCTAssertTrue(planner.active.isEmpty)
        await chat.ask(planner: planner, provider: .apple) { _, _ in "[{}" }
        XCTAssertTrue(chat.issue?.contains("unreadable") == true)
        XCTAssertEqual(chat.messages.filter { $0.isUser && $0.text == "Save" }.count, 1)
        XCTAssertTrue(planner.active.isEmpty)
    }

    func testOnlyOuterJSONFenceIsRemoved() throws {
        let edits = try SuggestedEdit.decode("""
        ```json
        [{"action":"create_note","title":"Example","body":"Use ```swift fences"}]
        ```
        """, records: [])
        XCTAssertEqual(edits.first?.body, "Use ```swift fences")
    }
}
