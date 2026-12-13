import ActivityKit
import SwiftUI
import WidgetKit

@MainActor final class TodaySurface: ObservableObject {
  @Published var status = ""
  @Published var widgetWarning: String?
  private var last: [TodaySnapshot] = []
  private var pendingManual = false
  private var pendingForeground = false
  private var updating = false
  private var queued = false
  func update(
    _ journal: Journal, _ board: PhoneTasks, manual: Bool = false, foreground: Bool = false
  ) async {
    guard !updating else {
      queued = true
      pendingForeground = pendingForeground || foreground
      pendingManual = pendingManual || manual
      return
    }
    updating = true
    defer {
      updating = false
      if queued {
        queued = false
        let start = pendingManual
        pendingManual = false
        let entered = pendingForeground
        pendingForeground = false
        Task { await update(journal, board, manual: start, foreground: entered) }
      }
    }
    let now = Date.now
    let cal = Calendar.current
    let day = cal.startOfDay(for: now)
    let blocks = journal.sessions
    var snapshots = (0..<8).compactMap { offset -> TodaySnapshot? in
      guard let date = cal.date(byAdding: .day, value: offset, to: day) else { return nil }
      let meals = journal.entries(on: date)
      let energy = LoggedEnergy(meals)
      let workouts = blocks.filter { cal.isDate($0.start, inSameDayAs: date) && $0.sport != .focus }
      let scheduled = workouts.filter { !$0.completed && $0.end > now }.prefix(10).map {
        TodaySnapshot.Workout(title: String($0.title.prefix(45)), start: $0.start, end: $0.end)
      }
      return TodaySnapshot(
        day: date, calories: Int((energy.calories ?? 0).rounded()),
        goal: journal.data.goal(on: date), partial: energy.isPartial, hasKnownCalories: energy.calories != nil,
        tasks: board.ready && board.issue == nil ? board.today(on: date).count : nil,
        scheduled: scheduled, hadTraining: !workouts.isEmpty,
        finishedTraining: !workouts.isEmpty && workouts.allSatisfy(\.completed),
        updated: last.first?.updated ?? now)
    }
    if snapshots != last {
      for i in snapshots.indices { snapshots[i].updated = now }
      if SnapshotStorage.save(snapshots) {
        WidgetCenter.shared.reloadTimelines(ofKind: "LifeOSToday")
        last = snapshots
        widgetWarning = nil
      } else {
        widgetWarning = "The widget could not update. It will retry when LifeOS is open."
      }
    }
    guard let state = snapshots.first else { return }
    let stale = min(
      cal.date(byAdding: .day, value: 1, to: day)!, state.scheduled.first?.end ?? .distantFuture)
    let content = ActivityContent(state: state, staleDate: stale)
    let prefs = UserDefaults.standard
    var active: Activity<TodayActivity>?
    for item in Activity<TodayActivity>.activities {
      if item.attributes.day != day {
        await item.end(nil, dismissalPolicy: .immediate)
      } else if item.activityState == .active || item.activityState == .stale {
        active = item
      }
    }
    if let active {
      if active.content.state != state { await active.update(content) }
      status = "Live Activity running"
      return
    }
    guard manual || (foreground && prefs.bool(forKey: "today.auto")) else { return }
    if !manual, let started = prefs.object(forKey: "today.started") as? Date,
      cal.isDateInToday(started)
    {
      return
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      status = "Allow Live Activities in iPhone Settings."
      return
    }
    do {
      _ = try Activity<TodayActivity>.request(attributes: TodayActivity(day: day), content: content)
      prefs.set(now, forKey: "today.started")
      status = "Live Activity running"
    } catch { status = error.localizedDescription }
  }
  func stop() async {
    UserDefaults.standard.set(false, forKey: "today.auto")
    for activity in Activity<TodayActivity>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
    status = "Stopped"
  }
}
