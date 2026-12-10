import DeviceActivity
import FamilyControls
import SwiftUI

@MainActor final class ScreenTimeStore: ObservableObject {
    @Published private(set) var policy: ScreenPolicy?
    @Published private(set) var authorized = false
    @Published var issue: String?
    @Published var showingPage = false
    @Published var chosen: ScreenTarget?
    @Published private(set) var starting = false
    private let center = DeviceActivityCenter()
    private var requestedSetup = false

    func authorization() {
        let status = AuthorizationCenter.shared.authorizationStatus
        authorized = status == .approved
        if #available(iOS 26.4, *), status == .approvedWithDataAccess { authorized = true }
    }

    func connect() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            authorization()
            if !authorized { issue = "Screen Time permission is required. Check LifeOS access in Settings." }
            else { issue = nil }
        } catch { issue = "Screen Time could not connect. Check Screen Time access for LifeOS on your iPhone." }
        objectWillChange.send()
    }

    private func change(_ edit: (inout ScreenPolicy?) -> Void) -> Bool {
        do {
            policy = try ScreenStorage.access(edit)
            return true
        } catch {
            issue = "LifeOS could not read or save Screen Time protection. Check the app group and signing configuration."
            return false
        }
    }

    func refresh(board: PhoneTasks) {
        authorization()
        guard ScreenStorage.directory != nil || requestedSetup else { return }
        guard change({ _ in }), let current = policy else { return }
        if let request = current.request {
            chosen = request.target
            showingPage = true
            _ = change { if $0?.request?.id == request.id { $0?.request = nil } }
        }
        guard authorized else {
            _ = change { $0?.window = nil; $0?.monitoring = false }
            return
        }
        if let from = current.pendingFrom, from <= .now, let next = current.pending {
            let previous = current.activity
            guard change({ state in
                state?.plan = next
                state?.pending = nil; state?.pendingFrom = nil
                state?.generation = UUID(); state?.monitoring = false; state?.window = nil
            }) else { return }
            center.stopMonitoring([previous])
        }
        if let window = policy?.window, !center.activities.contains(window.monitor) {
            _ = change { if $0?.window?.id == window.id { $0?.window = nil } }
        }
        if let policy, !policy.monitoring || !center.activities.contains(policy.activity) {
            register()
        }
        if board.ready || board.issue != nil { reconcile(board) }
    }

    func save(_ plan: ScreenPlan, board: PhoneTasks) {
        authorization()
        guard authorized, plan.count > 0, plan.budgets.count == 7,
              plan.budgets.allSatisfy(ScreenPlan.limits.contains) else { return }
        let selection = plan.selection
        guard selection.applicationTokens.count <= 50, selection.webDomainTokens.count <= 50, selection.categoryTokens.count <= 50 else {
            issue = "Choose up to 50 apps, 50 categories and 50 websites so Screen Time can shield every selection."
            return
        }
        requestedSetup = true
        issue = nil
        guard change({ state in
            if state == nil { state = ScreenPolicy(plan: plan) }
            else { state?.queue(plan, now: .now) }
        }) else { return }
        refresh(board: board)
    }

    private func register() {
        guard let policy else { return }
        guard change({ $0?.window = nil; $0?.monitoring = false }) else { return }
        let schedule = DeviceActivitySchedule(intervalStart: .init(hour: 0, minute: 0), intervalEnd: .init(hour: 23, minute: 59, second: 59), repeats: true)
        do {
            try center.startMonitoring(policy.activity, during: schedule)
            _ = change { $0?.monitoring = true }
            issue = nil
        } catch {
            issue = "Screen Time could not start the daily monitor. Your selected apps stay shielded. Tap Retry."
        }
    }

    func reconcile(_ board: PhoneTasks) {
        guard policy != nil else { return }
        let now = Date.now
        func key(_ task: WorkspaceTask) -> String { task.id.deletingPathExtension().lastPathComponent.lowercased() }
        let planned = Set(board.tasks.filter { $0.lane(on: now) == .today && (!$0.completed || $0.completedAt.map(Calendar.current.isDateInToday) == true) }.map(key))
        let completed = Set(board.tasks.filter { $0.completed && $0.completedAt.map(Calendar.current.isDateInToday) == true }.map(key))
        _ = change { $0?.verify(planned: planned, completed: completed, valid: board.ready && board.issue == nil) }
    }

    func start(target: ScreenTarget, minutes: Int, board: PhoneTasks) async {
        guard !board.busy, !starting else { return }
        starting = true
        defer { starting = false }
        await board.refresh()
        refresh(board: board)
        guard authorized, board.ready, board.issue == nil, let current = policy,
              center.activities.contains(current.activity),
              let window = current.makeWindow(for: target, minutes: minutes, now: .now) else {
            issue = "This access window is unavailable. Check your tasks, remaining time and midnight reset."
            return
        }
        // Register the relock before making an exception or deducting any budget.
        do {
            let stale = center.activities.filter { $0.rawValue.hasPrefix("lifeos.window.") }
            if !stale.isEmpty { center.stopMonitoring(stale) }
            try center.startMonitoring(window.monitor, during: window.schedule)
        } catch {
            issue = "Screen Time could not schedule the app to lock again. Your minutes are still available."
            return
        }
        var reserved = false
        let saved = change { state in
            guard state?.generation == current.generation else { return }
            reserved = state?.reserve(window, now: .now) == true
        }
        if !saved || !reserved {
            center.stopMonitoring([window.monitor])
            if saved { issue = "Your budget or tasks changed. Choose your time again." }
        } else { issue = nil }
    }

    func readStatus() {
        if policy != nil { _ = change { _ in } }
    }
}
