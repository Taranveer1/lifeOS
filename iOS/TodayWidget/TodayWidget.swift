import ActivityKit
import SwiftUI
import WidgetKit

private func url(_ destination: String) -> URL { URL(string: "lifeos://today/" + destination)! }
private struct TodayEntry: TimelineEntry {
  var date: Date
  var snapshot: TodaySnapshot?
}
private struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> TodayEntry { .init(date: .now, snapshot: nil) }
  func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
    completion(
      .init(
        date: .now,
        snapshot: SnapshotStorage.read().first { Calendar.current.isDateInToday($0.day) }))
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
    let now = Date.now
    let calendar = Calendar.current
    let snapshots = SnapshotStorage.read()
    let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now)!)
    var changes = Set([now, midnight])
    for snapshot in snapshots {
      if snapshot.day > now { changes.insert(snapshot.day) }
      for session in snapshot.scheduled where session.end > now { changes.insert(session.end) }
    }
    let entries = changes.sorted().map { date in
      TodayEntry(
        date: date, snapshot: snapshots.first { calendar.isDate($0.day, inSameDayAs: date) })
    }
    completion(Timeline(entries: entries, policy: .after(midnight)))
  }
}
private struct PinnedToday: Widget {
  let kind = "LifeOSToday"
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: Provider()) { entry in
      VStack(alignment: .leading) {
        if let s = entry.snapshot, Calendar.current.isDate(s.day, inSameDayAs: entry.date) {
          Text(s.foodSummary).font(.headline)
          Text("\(s.tasks.map(String.init) ?? "—") \(s.tasks == 1 ? "task" : "tasks") · \(s.training(at:entry.date))").font(
            .caption)
          Text(
            (s.workout(at: entry.date).map {
              $0.start.formatted(date: .omitted, time: .shortened) + " · "
            } ?? "") + "As of "
              + s.updated.formatted(.dateTime.weekday(.abbreviated).hour().minute())
          ).font(.caption2).lineLimit(1)
        } else {
          Text("LifeOS Today").bold()
          Text("Open for today’s summary").font(.caption)
        }
      }.privacySensitive().containerBackground(.fill.tertiary, for: .widget).widgetURL(url("home"))
    }.configurationDisplayName("LifeOS Today").description(
      "Calories, remaining tasks, and your training schedule."
    ).supportedFamilies([.accessoryRectangular])
  }
}
private struct ActivityPanel: View {
  var state: TodaySnapshot
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(
          Calendar.current.isDateInToday(state.day)
            ? "LifeOS Today" : state.day.formatted(.dateTime.weekday(.wide))
        ).font(.caption.bold())
        Spacer()
        Text(state.updated, style: .time).font(.caption2)
      }
      HStack(alignment: .top, spacing: 5) {
        tile("food", "fork.knife", state.food, state.foodLabel, .orange)
        tile("tasks", "checkmark", state.tasks.map(String.init) ?? "—", "Tasks left", .mint)
        let workout = state.workout(at: .now)
        tile(
          "training", "figure.run",
          workout?.start.formatted(date: .omitted, time: .shortened) ?? "—",
          state.training(at: .now), .cyan)
      }
    }.padding(.horizontal, 14).padding(.vertical, 10).foregroundStyle(.white).privacySensitive()
  }
  private func tile(
    _ route: String, _ icon: String, _ value: String, _ label: String, _ tint: Color
  ) -> some View {
    Link(destination: url(route)) {
      VStack(spacing: 4) {
        Image(systemName: icon).foregroundStyle(tint).padding(6).overlay(
          Circle().stroke(tint.opacity(0.55), lineWidth: 2))
        Text(value).font(.headline.monospacedDigit())
        Text(label).font(.caption2).multilineTextAlignment(.center).lineLimit(2)
      }.frame(maxWidth: .infinity)
    }
  }
}
private struct LiveToday: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: TodayActivity.self) { context in
      ActivityPanel(state: context.state).activityBackgroundTint(.black.opacity(0.92)).widgetURL(
        url("home"))
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.center) { ActivityPanel(state: context.state) }
      } compactLeading: {
        Image(systemName: "checkmark.circle").foregroundStyle(.mint)
      } compactTrailing: {
        Text(context.state.tasks.map(String.init) ?? "—").monospacedDigit()
      } minimal: {
        Image(systemName: "circle.hexagongrid.fill").foregroundStyle(.mint)
      }
      .widgetURL(url("home"))
    }
  }
}
@main struct LifeOSWidgets: WidgetBundle {
  var body: some Widget {
    PinnedToday()
    LiveToday()
  }
}
