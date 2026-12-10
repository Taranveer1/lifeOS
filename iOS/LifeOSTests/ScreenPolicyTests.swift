import XCTest
import ManagedSettings
@testable import LifeOS

final class ScreenPolicyTests: XCTestCase {
    // Opaque synthetic tokens exercise identity comparisons without real device selections.
    private func token<T: Decodable>(_ type: T.Type, _ byte: UInt8) throws -> T {
        let bytes = Data(repeating: byte, count: 32)
        return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(["data": bytes]))
    }

    func testTasksCannotBeBypassedByMovingRemovingOrDisconnecting() {
        var p = ScreenPolicy(plan: ScreenPlan())
        p.monitoring = true
        p.verify(planned: [], completed: [], valid: true)
        XCTAssertFalse(p.canUse(at: .now))
        p.verify(planned: ["A", "B"], completed: ["A"], valid: true)
        p.verify(planned: [], completed: ["A"], valid: true)
        XCTAssertEqual(p.outstanding, ["B"])
        p.verify(planned: [], completed: ["A", "B"], valid: false)
        XCTAssertFalse(p.canUse(at: .now))
        p.verify(planned: [], completed: ["A", "B"], valid: true)
        XCTAssertTrue(p.canUse(at: .now))
        p.verify(planned: ["C"], completed: ["A", "B"], valid: true)
        XCTAssertFalse(p.canUse(at: .now))
    }

    func testOnlyChosenAppUnlocksThenRelocksThroughCooldown() throws {
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let a = try token(ApplicationToken.self, 1), b = try token(ApplicationToken.self, 2)
        let site = try token(WebDomainToken.self, 3)
        let category = try token(ActivityCategoryToken.self, 4)
        var plan = ScreenPlan()
        plan.budgets = Array(repeating: 15, count: 7)
        plan.selection.applicationTokens = [a, b]
        plan.selection.webDomainTokens = [site]
        plan.selection.categoryTokens = [category]
        var p = ScreenPolicy(plan: plan)
        p.monitoring = true
        p.verify(planned: ["A"], completed: ["A"], valid: true)
        XCTAssertNil(p.makeWindow(for: .app(a), minutes: 16, now: now))
        let w = try XCTUnwrap(p.makeWindow(for: .app(a), minutes: 5, now: now))
        XCTAssertTrue(p.reserve(w, now: now))
        XCTAssertEqual(w.ends.timeIntervalSince(now), 300)
        XCTAssertFalse(p.reserve(w, now: now))
        p = try JSONDecoder().decode(ScreenPolicy.self, from: JSONEncoder().encode(p))
        let active = p.shieldTokens(at: now.addingTimeInterval(299))
        XCTAssertEqual(active.apps, [b])
        XCTAssertEqual(active.sites, [site])
        XCTAssertEqual(active.exceptApps, [a])
        XCTAssertTrue(active.exceptSites.isEmpty)
        XCTAssertEqual(p.shieldTokens(at: w.ends).apps, [a,b])
        p.advance(to: w.ends)
        XCTAssertEqual(p.used, 5)
        XCTAssertNil(p.window)
        XCTAssertFalse(p.canUse(at: w.ends.addingTimeInterval(299)))
        let later = w.ends.addingTimeInterval(300)
        XCTAssertTrue(p.canUse(at: later))
        let last = try XCTUnwrap(p.makeWindow(for: .site(site), minutes: 10, now: later))
        XCTAssertTrue(p.reserve(last, now: later))
        XCTAssertEqual(p.used, 15)
        XCTAssertTrue(p.shieldTokens(at: later).sites.isEmpty)
        XCTAssertEqual(p.shieldTokens(at: later).apps, [a,b])
        p.advance(to: last.ends.addingTimeInterval(301))
        XCTAssertFalse(p.canUse(at: last.ends.addingTimeInterval(301)))
        p.advance(to: now.addingTimeInterval(86400))
        XCTAssertEqual(p.used, 0)
        XCTAssertFalse(p.verified)
    }

    func testFiveMinuteBackgroundScheduleEndsAtGrantExpiry() throws {
        let now = Date.now
        let expiry = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 + 300))
        let token = try token(ApplicationToken.self, 1)
        let window = AccessWindow(id: UUID(), target: .app(token), minutes: 5, starts: now, ends: expiry)
        let interval = try XCTUnwrap(window.schedule.nextInterval)
        XCTAssertTrue(interval.contains(now))
        XCTAssertEqual(interval.end.timeIntervalSince1970, expiry.timeIntervalSince1970, accuracy: 1)
    }

    func testConcurrentClaimsCannotDoubleSpend() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try token(ApplicationToken.self, 1)
        var plan = ScreenPlan()
        plan.selection.applicationTokens = [a]
        try ScreenStorage.transaction(in: dir, apply: { _ in }) { state in
            state = ScreenPolicy(plan: plan)
            state?.monitoring = true
            state?.verify(planned: ["A"], completed: ["A"], valid: true)
        }
        let start = Date.now
        let proposal = AccessWindow(id: UUID(), target: .app(a), minutes: 5, starts: start, ends: start.addingTimeInterval(300))
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            do { try ScreenStorage.transaction(in: dir, apply: { _ in }) { _ = $0?.reserve(proposal, now: .now) } }
            catch { XCTFail(error.localizedDescription) }
        }
        let stored = try XCTUnwrap(ScreenStorage.transaction(in: dir, apply: { _ in }) { _ in })
        XCTAssertEqual(stored.used, 5)
        XCTAssertEqual(stored.window?.id, proposal.id)
    }
}
