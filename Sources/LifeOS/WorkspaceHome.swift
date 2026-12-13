import SwiftUI

struct WorkspaceHome: View {
    @EnvironmentObject private var planner: Planner
    @State private var expandedQueue = false
    let openBoard: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let now = timeline.date
            let tasks = planner.boardTasks()
            let backlog = tasks.filter { !$0.completed && PlanningLane.lane(for: $0, on: now) == .backlog }
            let queue = tasks.filter {
                !$0.completed && $0.state != .waiting && PlanningLane.lane(for: $0, on: now) == .today
            }
            let event = planner.active.filter {
                $0.kind == .event && !$0.allDay && ($0.date ?? .distantPast) > now &&
                Calendar.current.isDateInToday($0.date ?? .distantPast)
            }.min { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FocusControls(timer: planner.focus)
                    if !planner.demo { HomeSyncStatus(bridge: planner.taskMirror) }
                    VStack(alignment: .leading, spacing: 10) {
                        heading("Task queue", count: queue.count, symbol: "list.number")
                        if let event, let start = event.date {
                            let minutes = max(0, Int(start.timeIntervalSince(now) / 60))
                            Label("\(event.title) · \(start.formatted(date: .omitted, time: .shortened)) · in \(plannerDuration(minutes: minutes))", systemImage: "calendar")
                                .font(.callout).foregroundStyle(muted).lineLimit(1)
                            if let first = queue.first, (first.estimatedMinutes ?? 0) > minutes,
                               let quick = queue.first(where: { ($0.estimatedMinutes ?? Int.max) <= minutes }) {
                                Button("Fits before then · " + quick.title) { planner.select(quick.id) }.buttonStyle(.link)
                            }
                        }
                        if queue.isEmpty { empty("No tasks waiting for you today.") }
                        ForEach(queue.prefix(expandedQueue ? queue.count : 3)) { item in
                            let detail = [item.folder, item.estimatedMinutes.map { plannerDuration(minutes: $0) } ?? ""]
                                .filter { !$0.isEmpty }.joined(separator: " · ")
                            taskRow(item, detail: detail)
                        }
                        if queue.count > 3 {
                            Button(expandedQueue ? "Show fewer" : "Show all \(queue.count) tasks") { expandedQueue.toggle() }
                                .buttonStyle(.link)
                        }
                    }.plannerCard()
                    HStack {
                        heading("Backlog", count: backlog.count, symbol: "tray")
                        Spacer()
                        Button("Open board", action: openBoard).buttonStyle(.link)
                    }.plannerCard()
                    HomeActivity(tasks: tasks + planner.archivedItems.filter { $0.kind == .task }, now: now, timer: planner.focus) {
                        planner.navigate(.analytics)
                    }
                }.padding(.horizontal, 20).padding(.bottom, 18)
            }
        }
    }

    private func heading(_ title: String, count: Int, symbol: String) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: symbol).font(.headline)
            Text(count.formatted()).font(.caption.bold()).foregroundStyle(coral)
                .padding(.horizontal, 7).padding(.vertical, 3).background(coral.opacity(0.12), in: Capsule())
        }
    }

    private func empty(_ message: String) -> some View {
        Text(message).font(.callout).foregroundStyle(muted)
    }

    private func taskRow(_ item: Item, detail: String) -> some View {
        HStack {
            Button { planner.select(item.id) } label: {
                HStack {
                    Text(item.title).lineLimit(1)
                    Spacer()
                    Text(detail).font(.caption).foregroundStyle(muted).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(muted)
                }.padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !item.readOnly {
                Menu {
                    Button("Complete") { planner.toggle(item, selectSaved: false) }
                    Button("Plan for tomorrow") {
                        if let next = Calendar.current.date(byAdding: .day, value: 1, to: .now) {
                            _ = planner.setPlannedDay(Item.dayKey(next), for: item.id)
                        }
                    }
                    Button("Return to backlog") { _ = planner.setPlannedDay(nil, for: item.id, placement: .backlog) }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton)
                    .fixedSize().accessibilityLabel("Review " + item.title)
            }
            FocusButton(timer: planner.focus, task: item).buttonStyle(PlannerActionStyle())
        }
    }
}

private struct HomeActivity: View {
    let tasks: [Item]
    let now: Date
    @ObservedObject var timer: FocusTimer
    let openReports: () -> Void

    var body: some View {
        let today = Calendar.current.startOfDay(for: now)
        let start = Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
        let completed = tasks.filter { $0.completed && $0.completedAt.map { (start...now).contains($0) } == true }
        let work = (timer.log.sessions ?? []).filter { $0.phase == .focus && (start...now).contains($0.started) }
        let minutes = Int(work.reduce(0) { $0 + $1.seconds } / 60)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Last 7 days", systemImage: "chart.bar").font(.headline)
                Spacer()
                Button("View analytics", action: openReports).buttonStyle(.link)
            }
            HStack {
                metric(completed.count.formatted(), "Tasks completed")
                metric(plannerDuration(minutes: minutes), "Focus on this Mac")
                metric(work.count.formatted(), "Focus sessions")
            }
        }.plannerCard()
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeSyncStatus: View {
    @ObservedObject var bridge: TaskReminderBridge
    var body: some View {
        if let issue = bridge.issue {
            Label(issue, systemImage: "exclamationmark.icloud").font(.callout).foregroundStyle(.orange)
        } else if bridge.enabled || bridge.status == "Paused" {
            Label(bridge.status, systemImage: "icloud").font(.caption).foregroundStyle(muted)
        }
    }
}
