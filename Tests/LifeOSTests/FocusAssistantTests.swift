import XCTest
@testable import LifeOS

final class FocusAssistantTests: XCTestCase {
    func isolatedDefaults() -> UserDefaults {
        let name = "LifeOS.FocusTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    @MainActor func testPauseRelaunchAndEndOnlyCreditFocusedSeconds() {
        let defaults = isolatedDefaults()
        let task = Item(kind: .task, title: "Review")
        let start = Date()
        let timer = FocusTimer(defaults: defaults, now: start, ticking: false)
        timer.start(task, at: start)
        timer.togglePause(at: start.addingTimeInterval(37))
        let restored = FocusTimer(defaults: defaults, now: start.addingTimeInterval(600), ticking: false)
        XCTAssertNil(restored.log.session?.deadline)
        XCTAssertEqual(restored.countdown, "24:23")
        restored.togglePause(at: start.addingTimeInterval(610))
        restored.start(Item(kind: .task, title: "Another task"), at: start.addingTimeInterval(615))
        restored.end(at: start.addingTimeInterval(633))
        restored.end(at: start.addingTimeInterval(640))
        XCTAssertEqual(restored.log.seconds[task.id], 60)
        XCTAssertNil(restored.log.session)
        XCTAssertFalse(task.completed)
    }

    @MainActor func testPersonalPomodoroPersistsAndNeverCreditsATask() {
        let defaults = isolatedDefaults()
        let start = Date()
        let timer = FocusTimer(defaults: defaults, now: start, ticking: false)
        timer.configure(.focus, minutes: 1)
        timer.start(at: start)
        timer.togglePause(at: start.addingTimeInterval(10))
        let restored = FocusTimer(defaults: defaults, now: start.addingTimeInterval(20), ticking: false)
        XCTAssertEqual(restored.log.session?.title, "Personal focus")
        XCTAssertEqual(restored.countdown, "0:50")
        restored.togglePause(at: start.addingTimeInterval(20))
        restored.advance(to: start.addingTimeInterval(71))
        XCTAssertEqual(restored.log.session?.phase, .shortBreak)
        XCTAssertTrue(restored.log.seconds.isEmpty)
        restored.end(at: start.addingTimeInterval(75))
        XCTAssertNil(restored.log.session)
    }

    func testTaskSectionOrderingAndYearBoundaries() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        let task = Item(kind: .task, title: "Review")
        var dated = task
        dated.date = calendar.date(byAdding: .day, value: 1, to: today)
        XCTAssertEqual(TaskListGroup(dated, now: today, calendar: calendar), .tomorrow)
        dated.completed = true
        XCTAssertEqual(TaskListGroup(dated, now: today, calendar: calendar), .completed)
        XCTAssertEqual(TaskListGroup(task, now: today, calendar: calendar), .inbox)
        XCTAssertEqual([TaskListGroup.completed, .tomorrow, .inbox, .today, .overdue].sorted(), [.inbox, .overdue, .today, .tomorrow, .completed])
    }

    @MainActor func testMenuFocusFitsCalendarGapWithoutChangingUsualDuration() {
        let timer = FocusTimer(defaults: isolatedDefaults(), ticking: false)
        let task = Item(kind: .task, title: "Review")
        timer.start(task, within: 0)
        XCTAssertNil(timer.log.session)
        timer.start(task, within: 7)
        XCTAssertEqual(timer.countdown, "7:00")
        timer.end()
        timer.start(task)
        XCTAssertEqual(timer.countdown, "25:00")
    }

    @MainActor func testLongBreakAndSleepRecoveryDontDuplicateFocus() {
        let defaults = isolatedDefaults()
        let task = Item(kind: .task, title: "Review")
        let timer = FocusTimer(defaults: defaults, ticking: false)
        timer.configure(.focus, minutes: 1)
        var start = Date()
        for round in 1...4 {
            timer.start(task, at: start)
            timer.advance(to: start.addingTimeInterval(61))
            XCTAssertEqual(timer.log.session?.phase, round == 4 ? .longBreak : .shortBreak)
            XCTAssertEqual(timer.countdown, round == 4 ? "14:59" : "4:59")
            timer.end(at: start.addingTimeInterval(70))
            start = start.addingTimeInterval(90)
        }
        timer.start(task, at: start)
        let reopened = FocusTimer(defaults: defaults, now: start.addingTimeInterval(3600), ticking: false)
        XCTAssertNil(reopened.log.session)
        XCTAssertEqual(reopened.log.seconds[task.id], 300)
        reopened.advance(to: start.addingTimeInterval(4000))
        XCTAssertEqual(reopened.log.seconds[task.id], 300)
    }

    func testRewritePreservesChecklistLinksAndEmphasis() throws {
        let rewrite = NoteWritingRequest(blockID: UUID(), source: "- [x] Review **this** at [Work](https://example.com).")
        XCTAssertTrue(rewrite.prompt.contains("Review ⟦0⟧this⟦1⟧ at ⟦2⟧."))
        XCTAssertEqual(try rewrite.interpret("Check ⟦0⟧details⟦1⟧ at ⟦2⟧."), "- [x] Check **details** at [Work](https://example.com).")
        XCTAssertThrowsError(try rewrite.interpret("Dropped link"))
        XCTAssertThrowsError(try rewrite.interpret("Two\nlines"))
        XCTAssertEqual(try NoteWritingRequest(blockID: nil, source: "Draft").interpret("One\nTwo"), "One\nTwo")
    }

    func testLocalFailureNeverCallsCloudAndCloudReadsOnlyExplicitSelection() async throws {
        var invoked = [Provider]()
        do {
            _ = try await AssistantEngine.route("Private", provider: .apple, local: { _ in throw PlannerError.message("Offline") }, cloud: { _, provider in invoked.append(provider); return "" })
            XCTFail("Unavailable model must report its failure")
        } catch { XCTAssertEqual(error.localizedDescription, "Offline") }
        XCTAssertTrue(invoked.isEmpty)
        let result = try await AssistantEngine.route("Draft", provider: .openai, local: { _ in XCTFail(); return "" }, cloud: { prompt, provider in invoked.append(provider); return prompt })
        XCTAssertEqual(result, "Draft")
        XCTAssertEqual(invoked, [.openai])
    }

    @MainActor func testAssistantNoteProposalRequiresApply() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let planner = Planner(demo: true, directory: url, examples: false)
        let chat = planner.chat
        chat.mode = "Suggest edits"
        chat.context = "None"
        chat.query = "Create a note"
        await chat.ask(planner: planner, provider: .apple) { _, _ in
            #"[{"action":"create_note","title":"Packing list","body":"- [ ] Boots"}]"#
        }
        XCTAssertTrue(planner.active.isEmpty)
        XCTAssertTrue(chat.apply(try XCTUnwrap(chat.proposals.first), planner: planner))
        XCTAssertEqual(planner.active.first?.kind, .note)
        XCTAssertEqual(planner.active.first?.body, "- [ ] Boots")
    }

    @MainActor func testConversationSurvivesRailChangesAndIsScopedToProvider() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let planner = Planner(demo: true, directory: url)
        let chat = planner.chat
        chat.query = "First question"
        await chat.ask(planner: planner, provider: .apple) { _, _ in "private response" }
        planner.select(try XCTUnwrap(planner.active.first?.id))
        planner.openRail(.assistant)
        chat.query = "Follow up"
        await chat.ask(planner: planner, provider: .apple) { prompt, _ in XCTAssertTrue(prompt.contains("private response")); return "Second answer" }
        XCTAssertEqual(chat.messages.count, 4)
        chat.query = "Different provider"
        await chat.ask(planner: planner, provider: .openai) { prompt, _ in XCTAssertFalse(prompt.contains("private response")); return "New answer" }
        XCTAssertEqual(chat.messages.count, 2)
        chat.reset()
        XCTAssertTrue(chat.messages.isEmpty)
    }
}

private final class ProviderFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let body: [String: Any]
        switch url.host {
        case "api.anthropic.com":
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "fixture")
            body = ["content": [["text": "stub"]]]
        case "generativelanguage.googleapis.com":
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fixture")
            body = ["candidates": [["content": ["parts": [["text": "stub"]]]]]]
        default:
            XCTAssertTrue(["api.openai.com", "api.x.ai"].contains(url.host))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            body = ["choices": [["message": ["content": "stub"]]]]
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension FocusAssistantTests {
    func testAllCloudAdaptersWithStubTransport() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProviderFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for provider in [Provider.openai, .grok, .gemini, .claude] {
            let reply = try await AssistantEngine.cloudAnswer("Demo prompt", provider: provider, key: "fixture", model: "demo", session: session)
            XCTAssertEqual(reply, "stub")
        }
    }
}
