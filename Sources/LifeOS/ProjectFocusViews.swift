import SwiftUI

struct TaskEstimatePicker: View {
    @Binding var minutes: Int?
    var compact = false

    var body: some View {
        if compact {
            let value = minutes.map(plannerDuration(minutes:)) ?? "Set estimate"
            Menu {
                Picker("Time estimate", selection: $minutes) { options }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 5) {
                    Text(value)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }.frame(minHeight: 25).contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel("Time estimate, " + value).help("Change time estimate")
        } else {
            Picker("Time estimate", selection: $minutes) { options }
        }
    }

    @ViewBuilder private var options: some View {
        Text("Unestimated").tag(Int?.none)
        ForEach(Array(Set([5,10,15,20,25,30,45,60,90,120] + [minutes].compactMap { $0 })).sorted(), id: \.self) { value in
            Text(plannerDuration(minutes: value)).tag(Optional(value))
        }
    }
}

struct MenuBarPlanner: View {
    @EnvironmentObject private var planner: Planner
    @State private var showOverdue = false
    @State private var entry = ""
    @State private var feedback = ""
    @State private var lastCompleted: (id: UUID, day: Date)?
    @ObservedObject var timer: FocusTimer
    let showFocus: () -> Void
    let showMain: () -> Void
    @State private var section = "Tasks"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: 30)) { tick in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "timer").font(.title3).foregroundStyle(coral)
                            .frame(width: 33, height: 33).background(coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(timer.log.session == nil ? "Ready to focus" : "Focus session").font(.system(size: 19, weight: .bold))
                            Text(timer.log.session == nil && timer.boardPomodoro ? "\(plannerDuration(minutes: timer.log.focusMinutes)) focus · \(plannerDuration(minutes: timer.log.shortMinutes)) break" : tick.date.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.caption).foregroundStyle(muted)
                        }
                        Spacer()
                        if timer.log.session != nil {
                            ToolButton(icon: "macwindow.on.rectangle", hint: "Open focus window", action: showFocus)
                        }
                        ToolButton(icon: "arrow.up.forward.app", hint: "Open LifeOS", action: showMain)
                    }.foregroundStyle(ink).padding(15).background(paper)
                    VStack(alignment: .leading, spacing: 12) {
                        FocusControls(timer: planner.focus)
                        PlannerTabs(label: "Menu bar view", choices: ["Tasks", "Agenda"], selection: $section)
                        if section == "Agenda" { agenda(now: tick.date) }
                        else { focusQueue(on: tick.date) }
                    }.padding(14)
                }
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(coral)
                TextField("Add a task for today…", text: $entry).textFieldStyle(.plain)
                    .accessibilityLabel("Add a task for today").onSubmit(addTask)
                Button(action: addTask) { Image(systemName: "return").frame(width: 23, height: 23) }
                    .buttonStyle(.plain).disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("Save task")
            }.padding(.horizontal, 10).frame(height: 34).background(soft, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 14).padding(.top, 11)
            HStack {
                if !feedback.isEmpty { Text(feedback).font(.caption).lineLimit(2) }
                if let lastCompleted {
                    Button("Undo") {
                        if let item = planner.active.first(where: { $0.id == lastCompleted.id }), item.isDone(on: lastCompleted.day) {
                            planner.toggle(item, on: lastCompleted.day, selectSaved: false)
                        }
                        self.lastCompleted = nil; feedback = planner.message ?? ""; planner.message = nil
                    }
                }
                Spacer()
                Button("Quick Add…") { showMain(); planner.capture = true }
                Button { showMain(); planner.connections = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
            }.buttonStyle(.plain).font(.caption).foregroundStyle(muted).padding(.horizontal, 17).padding(.vertical, 10)
        }.frame(width: 354, alignment: .leading).modifier(PlannerSurface())
            .onAppear {

                planner.refresh(focus: .now)
            }
            .onChange(of: entry) { _, value in if !value.isEmpty { feedback = ""; lastCompleted = nil } }
    }

    private func focusQueue(on date: Date) -> some View {
        let groups = Dictionary(grouping: planner.boardTasks().filter { !$0.completed && $0.id != timer.log.session?.taskID }) {
            PlanningLane.lane(for: $0, on: date)
        }
        let lanes: [PlanningLane] = [.today, .week, .backlog]
        let first = timer.log.session == nil ? lanes.compactMap { groups[$0]?.first }.first : nil
        return VStack(alignment: .leading, spacing: 10) {
            if let first {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Up next").font(.caption.weight(.semibold)).foregroundStyle(muted)
                    Text(first.title).font(.title3.weight(.semibold)).lineLimit(2)
                    Button {
                        if planner.beginTaskFocus(first) { showFocus() }
                    } label: {
                        Label(timer.boardPomodoro ? "Start Pomodoro" : "Start focus", systemImage: "play.fill")
                    }.buttonStyle(PlannerActionStyle(primary: true)).accessibilityIdentifier("menu-start-next")
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(coral.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            if groups.isEmpty {
                Text(timer.log.session == nil ? "Add a task below to start a Pomodoro." : "No other tasks in your queue.")
                    .foregroundStyle(muted).font(.callout)
            } else if groups.values.reduce(0, { $0 + $1.count }) > (first == nil ? 0 : 1) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(lanes, id: \.self) { lane in
                            let tasks = (groups[lane] ?? []).filter { $0.id != first?.id }
                            if !tasks.isEmpty {
                                Text(lane.rawValue).font(.caption.weight(.semibold)).foregroundStyle(muted)
                                ForEach(tasks) { task in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(task.title).font(.callout.weight(.medium)).lineLimit(2)
                                            if !task.folder.isEmpty { Text(task.folder).font(.caption).foregroundStyle(muted) }
                                        }
                                        Spacer()
                                        FocusButton(timer: timer, task: task, showFocus: showFocus)
                                            .buttonStyle(PlannerActionStyle())
                                    }.padding(.vertical, 3)
                                }
                            }
                        }
                    }
                }.frame(height: min(timer.log.session == nil ? 160 : 116, CGFloat(groups.values.reduce(0) { $0 + $1.count } - (first == nil ? 0 : 1)) * 48 + CGFloat(groups.count) * 22))
            }
        }
    }

    private func agenda(now: Date) -> some View {
        let today = planner.active.filter { $0.isOnAgenda(on: now) && !$0.isDone(on: now) }
        let overdue = planner.active.filter { $0.kind == .task && !$0.completed && ($0.date ?? .distantFuture) < Calendar.current.startOfDay(for: now) }
        let inboxCount = planner.active.filter { $0.kind == .task && planner.isInInbox($0) }.count
        let events = today.filter { $0.kind == .event && !$0.allDay && ($0.end ?? $0.date ?? .distantPast) > now }
        let next = events.first
        let remaining = (showOverdue ? overdue.filter { !$0.isOnAgenda(on: now) } : []) + today.filter { $0.id != next?.id && ($0.kind != .event || $0.allDay || ($0.end ?? $0.date ?? .distantPast) > now) }
        return VStack(alignment: .leading, spacing: 8) {
            if let next, let start = next.date {
                Button { showMain(); planner.select(next.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(start <= now ? "Happening now" : "Up next", systemImage: "calendar").font(.caption.bold()).foregroundStyle(coral)
                        Text(next.title).lineLimit(2).font(.headline)
                        Text(start.formatted(date: .omitted, time: .shortened) + (next.end.map { " – " + $0.formatted(date: .omitted, time: .shortened) } ?? "")).font(.caption).foregroundStyle(muted)
                    }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(coral.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain)
            }
            if !overdue.isEmpty {
                Button { showOverdue.toggle() } label: {
                    HStack { Label("\(overdue.count) overdue", systemImage: "clock.badge.exclamationmark"); Spacer(); Image(systemName: showOverdue ? "chevron.down" : "chevron.right") }
                        .font(.caption.weight(.semibold)).foregroundStyle(coral).padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if inboxCount > 0 {
                Button { showMain(); planner.boardList = nil; planner.navigate(.plan) } label: {
                    HStack { Label("\(inboxCount) in Backlog", systemImage: "tray"); Spacer(); Image(systemName: "chevron.right") }
                        .font(.caption.weight(.medium)).foregroundStyle(muted).padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if remaining.isEmpty && next == nil {
                Label(overdue.isEmpty ? "You’re clear for today" : "Nothing scheduled for today", systemImage: "checkmark.circle").foregroundStyle(muted).padding(.vertical, 12)
            } else if !remaining.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(remaining) { item in
                            HStack(spacing: 9) {
                                if item.kind == .task || item.kind == .habit {
                                    Button {
                                        planner.toggle(item, on: now, selectSaved: false)
                                        lastCompleted = planner.message == nil ? (item.id, now) : nil
                                        feedback = planner.message ?? "Completed “" + item.title + "”."
                                        planner.message = nil
                                    } label: {
                                        Image(systemName: "square").font(.system(size: 16)).foregroundStyle(muted)
                                    }.buttonStyle(.plain).disabled(item.readOnly).accessibilityLabel("Complete " + item.title)
                                } else { Image(systemName: item.kind.symbol).foregroundStyle(coral).frame(width: 16) }
                                Button { showMain(); planner.select(item.id) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).lineLimit(1).font(.callout.weight(.medium))
                                        if let date = item.date {
                                            let pastDue = item.kind == .task && date < Calendar.current.startOfDay(for: now)
                                            let showDeadline = item.kind == .task && !Calendar.current.isDate(date, inSameDayAs: now)
                                            Text(showDeadline ? "Due " + date.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened) : item.allDay ? "All day" : date.formatted(date: .omitted, time: .shortened))
                                                .foregroundStyle(pastDue ? coral : muted).font(.caption)
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if item.kind == .task { FocusButton(timer: planner.focus, task: item, showFocus: showFocus).buttonStyle(.plain) }
                            }.frame(height: 42)
                        }
                    }
                }.frame(height: CGFloat(min(remaining.count, 5)) * 42)
            }
        }
    }

    private func addTask() {
        do { let title = try planner.addMenuTask(entry); entry = ""; feedback = "Added “" + title + "”." }
        catch { feedback = error.localizedDescription }
    }


}
