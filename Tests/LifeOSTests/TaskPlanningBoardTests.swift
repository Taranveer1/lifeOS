import XCTest
import CryptoKit
@testable import LifeOS

final class TaskPlanningBoardTests: XCTestCase {
    func testListAssistantScopesRecordsInstructionsAndConversation() throws {
        let work = Item(kind: .task, title: "Review draft", folder: "Work")
        let home = Item(kind: .task, title: "Buy supplies", folder: "Home")
        let first = try AssistantPlanningContext(items: [work, home], selection: nil, scope: "Current list", list: "Work", listInstructions: "Review on Fridays")
        let second = try AssistantPlanningContext(items: [work, home], selection: nil, scope: "Current list", list: "Home")
        XCTAssertEqual(first.snapshot.records.map(\.id), [work.id])
        XCTAssertEqual(first.snapshot.listInstructions, "Review on Fridays")
        XCTAssertNotEqual(first.scopeKey, second.scopeKey)
        XCTAssertThrowsError(try AssistantPlanningContext(items: [work], selection: nil, scope: "Current list"))
    }

    @MainActor func testOutboundWebhookScopeSignatureAndRetryAcrossRelaunch() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var secrets: [String: String] = [:]
        var requests: [URLRequest] = []
        func open(_ status: Int) -> OutboundWebhooks {
            OutboundWebhooks(defaults: defaults, readSecret: { key, _ in try XCTUnwrap(secrets[key]) },
                             writeSecret: { secrets[$1] = $0 }, post: { requests.append($0); return status })
        }
        let hooks = open(503)
        try hooks.add(url: XCTUnwrap(URL(string: "https://example.invalid/test")), folder: "Work", workspace: "sample", events: [.completed])
        let target = try XCTUnwrap(hooks.destinations.first)
        let item = Item(kind: .task, title: "Sample", folder: "Work")
        hooks.enqueue(.created, item: item, workspace: "sample")
        hooks.enqueue(.completed, item: item, workspace: "other")
        XCTAssertEqual(hooks.pending(target), 0)
        hooks.enqueue(.completed, item: item, workspace: "sample")
        await hooks.flush()
        XCTAssertEqual(hooks.pending(target), 1)
        let recovered = open(204)
        await recovered.flush(now: .distantFuture)
        XCTAssertEqual(recovered.pending(target), 0)
        XCTAssertEqual(requests.count, 2)
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.httpBody, requests.first?.httpBody)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), requests.first?.value(forHTTPHeaderField: "Idempotency-Key"))
        let credentials = try JSONDecoder().decode([String: String].self, from: Data(XCTUnwrap(secrets[target.key]).utf8))
        let key = SymmetricKey(data: Data(try XCTUnwrap(credentials["secret"]).utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: try XCTUnwrap(request.httpBody), using: key)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-LifeOS-Signature"), mac.map { String(format: "%02x", $0) }.joined())
    }

    @MainActor func testExplicitCaptureMetadataSurvivesReloadAndKeepsLane() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let day = Calendar.current.date(byAdding: .day, value: 9, to: .now)!
        let time = Calendar.current.date(bySettingHour: 14, minute: 15, second: 0, of: day)!
        let timed = try planner.captureBoardTask("Review tomorrow 30m", folder: "Home", lane: .backlog, minutes: 37, due: time, allDay: false)
        let dated = try planner.captureBoardTask("Read", folder: "", lane: .today, due: day)
        let cleared = try planner.captureBoardTask("Call tomorrow", folder: "", lane: .week, clearDue: true)
        let reopened = Planner(demo: true, directory: directory, examples: false)
        let saved = try XCTUnwrap(reopened.storedRecord(id: timed.id))
        XCTAssertEqual(saved.revision, timed.revision)
        XCTAssertEqual(saved.date, time)
        XCTAssertFalse(saved.allDay)
        XCTAssertEqual(saved.estimatedMinutes, 37)
        XCTAssertEqual(PlanningLane.lane(for: saved, on: .now), .backlog)
        XCTAssertTrue(dated.allDay)
        XCTAssertEqual(dated.date, Calendar.current.startOfDay(for: day))
        XCTAssertEqual(PlanningLane.lane(for: dated, on: .now), .today)
        XCTAssertNil(cleared.date)
        XCTAssertThrowsError(try planner.captureBoardTask("  ", folder: "", lane: .backlog, minutes: 30, due: day))
    }

    @MainActor func testLaneComposerFiltersAndRedo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let task = try planner.captureBoardTask("Call tomorrow", folder: "Work", lane: .week, minutes: 30, notes: "Bring proposal")
        XCTAssertEqual(task.body, "Bring proposal")
        XCTAssertEqual(task.estimatedMinutes, 30)
        var filter = BoardTaskFilter()
        filter.estimate = .short
        filter.date = .future
        XCTAssertTrue(filter.includes(task, now: .now))
        filter.estimate = .medium
        XCTAssertFalse(filter.includes(task, now: .now))
        XCTAssertTrue(planner.undoEdit())
        XCTAssertTrue(planner.redoEdit())
        XCTAssertFalse(try XCTUnwrap(planner.storedRecord(id: task.id)).deleted)
        XCTAssertTrue(planner.planForToday(task))
        XCTAssertTrue(planner.undoEdit())
        XCTAssertTrue(planner.redoEdit())
        XCTAssertEqual(planner.storedRecord(id: task.id)?.plannedDay, Item.dayKey(.now))
        XCTAssertTrue(planner.undoEdit())
        _ = try planner.captureBoardTask("Another task", folder: "", lane: .backlog)
        XCTAssertFalse(planner.canRedoEdit)
    }

    @MainActor func testWorkspacePollSeesExternalTasksAndPreservesConcurrentCapture() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let workspace = try Workspace(directory)
        let external = try workspace.write(Item(kind: .task, title: "From another window"))
        await planner.pollWorkspace()
        XCTAssertEqual(planner.storedRecord(id: external.id), external)

        let refresh = Task { await planner.pollWorkspace() }
        await Task.yield()
        let captured = try planner.captureBoardTask("Book a room", folder: "Work", lane: .week)
        await refresh.value
        let task = try XCTUnwrap(planner.storedRecord(id: captured.id))
        XCTAssertEqual(task.folder, "Work")
        XCTAssertEqual(PlanningLane.lane(for: task, on: .now), .week)
    }

    @MainActor func testCaptureMovePrioritizeAndFinishAcrossRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false, initialPage: .plan)
        _ = try planner.addBacklogTask("Send brief tomorrow at 3 pm", folder: "Work")
        _ = try planner.addBacklogTask("Book room", folder: "Work")
        let task = try XCTUnwrap(planner.boardTasks(in: "Work").first { $0.title == "Send brief" })
        let due = try XCTUnwrap(task.date)
        XCTAssertEqual(PlanningLane.lane(for: task, on: .now), .backlog)
        planner.prioritizeOnBoard(task.id)
        let week = Item.dayKey(PlanningLane.weekStart(.now))
        XCTAssertTrue(planner.setPlannedDay(nil, for: task.id, placement: .week(week)))
        func current() throws -> Item { try XCTUnwrap(planner.storedRecord(id: task.id)) }
        XCTAssertEqual(PlanningLane.lane(for: try current(), on: .now), .week)
        XCTAssertTrue(planner.planForToday(try current()))
        XCTAssertEqual(PlanningLane.lane(for: try current(), on: .now), .today)
        XCTAssertEqual(try current().date, due)
        XCTAssertTrue(planner.undoEdit())
        XCTAssertEqual(PlanningLane.lane(for: try current(), on: .now), .week)

        let reopened = Planner(demo: true, directory: directory, examples: false)
        let first = try XCTUnwrap(reopened.boardTasks(in: "Work").first)
        XCTAssertEqual(first.id, task.id)
        XCTAssertEqual(PlanningLane.lane(for: first, on: .now), .week)
        reopened.focus.start(first, at: Date.now.addingTimeInterval(-10))
        reopened.toggle(first, selectSaved: false)
        XCTAssertNil(reopened.focus.log.session)
        XCTAssertGreaterThan(reopened.focus.log.seconds[first.id, default: 0], 0)
        XCTAssertEqual(reopened.storedRecord(id: first.id)?.completed, true)
        reopened.archive(first)
        XCTAssertFalse(reopened.boardTasks().contains { $0.id == first.id })
        let archived = try XCTUnwrap(reopened.archivedItems.first)
        reopened.archive(archived, restore: true)
        XCTAssertTrue(reopened.boardTasks().contains { $0.id == first.id })
    }

    @MainActor func testStartDefaultsToPomodoroAndCanSwitchAwayFromPausedSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let task = try planner.captureBoardTask("First", folder: "", lane: .backlog)
        let next = try planner.captureBoardTask("Second", folder: "", lane: .week)
        let timer = planner.focus
        timer.start(at: Date.now.addingTimeInterval(-10))
        timer.togglePause()
        XCTAssertTrue(planner.beginTaskFocus(task))
        XCTAssertEqual(timer.log.session?.taskID, task.id)
        XCTAssertNil(timer.log.session?.taskClock)
        XCTAssertEqual(timer.log.session?.duration, 25 * 60)
        XCTAssertEqual(timer.log.sessions?.count, 1)
        timer.togglePause()
        XCTAssertTrue(planner.beginTaskFocus(task))
        XCTAssertNotNil(timer.log.session?.deadline)
        XCTAssertEqual(timer.log.sessions?.count, 1)
        XCTAssertTrue(planner.beginTaskFocus(next))
        XCTAssertEqual(timer.log.session?.taskID, next.id)
        XCTAssertFalse(try XCTUnwrap(planner.storedRecord(id: task.id)).completed)
        timer.takeBreak()
        XCTAssertTrue(planner.beginTaskFocus(next))
        XCTAssertEqual(timer.log.session?.phase, .focus)
    }

    @MainActor func testEstimateOvertimePauseResumeAndHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        _ = try planner.addBacklogTask("Write outline 1hr 15min")
        let task = try XCTUnwrap(planner.boardTasks().first)
        XCTAssertEqual(task.title, "Write outline")
        XCTAssertEqual(task.estimatedMinutes, 75)
        let start = Date.now
        let timer = planner.focus
        timer.boardPomodoro = false
        timer.startBoardTask(task, at: start)
        timer.togglePause(at: start.addingTimeInterval(4510))
        XCTAssertEqual(timer.countdown, "+0:10")
        timer.togglePause(at: start.addingTimeInterval(4550))
        timer.end(at: start.addingTimeInterval(4560))
        XCTAssertEqual(timer.log.seconds[task.id], 4520)
        XCTAssertEqual(timer.log.sessions?.last?.seconds, 4520)
        var unestimated = task
        unestimated.estimatedMinutes = nil
        timer.startBoardTask(unestimated, at: start)
        timer.advance(to: start.addingTimeInterval(12))
        XCTAssertEqual(timer.countdown, "0:12")
    }

    @MainActor func testRecurringBoardCaptureUsesChosenDateAndCadence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let due = try XCTUnwrap(FoodDate.parse("2026-12-05"))
        for (rule, expected) in [(RepeatRule.daily, "2026-12-06"), (.weekly, "2026-12-12"),
                                 (.monthly, "2027-01-05"), (.yearly, "2027-12-05")] {
            let task = try planner.captureBoardTask(rule.rawValue, folder: "Home", lane: .backlog, minutes: 30, due: due, repeatRule: rule)
            planner.toggle(task)
            planner.reloadDisk()
            let next = try XCTUnwrap(planner.active.first { $0.title == task.title && !$0.completed })
            XCTAssertEqual(next.date.map { Item.dayKey($0) }, expected)
            XCTAssertEqual(next.repeatRule, rule)
            XCTAssertEqual(next.estimatedMinutes, 30)
        }
    }

    @MainActor func testLocalRepeatCreatesOneNextOccurrenceAcrossRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planner = Planner(demo: true, directory: directory, examples: false)
        let due = try XCTUnwrap(FoodDate.parse("2026-12-05"))
        let task = Item(kind: .task, title: "Weekly review", date: due, allDay: true, repeatRule: .weekly,
                        folder: "Work", subtasks: [Subtask(title: "Check notes", done: true)])
        XCTAssertTrue(planner.save(task, original: nil, destination: nil))
        planner.toggle(try XCTUnwrap(planner.active.first { $0.id == task.id }))
        let reopened = Planner(demo: true, directory: directory, examples: false)
        reopened.reloadDisk()
        let pending = reopened.active.filter { $0.title == task.title && !$0.completed }
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.date.map { Item.dayKey($0) }, "2026-12-12")
        XCTAssertEqual(pending.first?.subtasks.first?.done, false)
    }

    func testScheduledCardsCrossWeekBoundaryOnMonday() throws {
        let calendar = Calendar.current
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6)))
        let monday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: sunday))
        let tuesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: monday))
        let task = Item(kind: .task, title: "Call", date: tuesday)
        XCTAssertEqual(PlanningLane.lane(for: task, on: sunday), .backlog)
        XCTAssertEqual(PlanningLane.lane(for: task, on: monday), .week)
        XCTAssertEqual(PlanningLane.lane(for: task, on: tuesday), .today)
    }
}
