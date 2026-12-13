import SwiftUI

private struct FocusTaskDetails: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var draft: Item
    @State private var subtask = ""

    init(item: Item) {
        self.item = item
        _original = State(initialValue: item)
        _draft = State(initialValue: item)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notes").font(.headline)
            TextEditor(text: $draft.body).frame(height: 75).disabled(item.readOnly)
            Text("Subtasks").font(.headline)
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach($draft.subtasks) { $step in Toggle(step.title, isOn: $step.done) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 100).disabled(item.readOnly)
            if !item.readOnly {
                TextField("Add a subtask", text: $subtask).onSubmit { appendSubtask() }
                Button("Save") {
                    appendSubtask()
                    if planner.save(draft, original: original, destination: original.apple?.calendarID, selectSaved: false) { dismiss() }
                }.buttonStyle(PlannerActionStyle(primary: true))
            }
        }.padding(14).frame(width: 270)
    }

    @State private var original: Item
    private func appendSubtask() {
        let title = subtask.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { draft.subtasks.append(Subtask(title: title)); subtask = "" }
    }
}

private extension FocusSession {
    var symbol: String {
        if deadline == nil { return "pause.fill" }
        return phase == .focus ? "waveform" : "cup.and.saucer.fill"
    }

    var status: String {
        let name = phase == .focus && taskClock == nil ? "Pomodoro" : phase.rawValue
        return deadline == nil ? name + " paused" : name
    }

    func clockLabel(at now: Date) -> String {
        if taskClock == .elapsed { return "Elapsed" }
        if taskClock == .estimate && balance(at: now) < 0 { return "Over estimate" }
        return "Remaining"
    }
}

private struct FocusActions: View {
    @EnvironmentObject private var planner: Planner
    let timer: FocusTimer
    let session: FocusSession
    var openPanel: (() -> Void)?
    var body: some View {
        HStack(spacing: 7) {
            Button(session.deadline == nil ? "Resume" : "Pause") { timer.togglePause() }
                .buttonStyle(PlannerActionStyle())
            if let item = planner.active.first(where: { $0.id == session.taskID && !$0.completed && !$0.readOnly }) {
                Button { planner.toggle(item, selectSaved: false) } label: {
                    Label("Done", systemImage: "checkmark")
                }.buttonStyle(PlannerActionStyle(primary: true)).accessibilityIdentifier("board-finish")
            }
            Menu {
                if let openPanel { Button("Open floating timer", action: openPanel) }
                if session.phase == .focus { Button("Take a break") { timer.takeBreak() } }
                else if let task = planner.active.first(where: { $0.id == session.taskID && !$0.completed }) {
                    Button("Start next focus interval") { planner.beginTaskFocus(task) }
                }
                Button(session.phase == .focus ? "Stop focus" : "End break") { timer.end() }
            } label: {
                Image(systemName: "ellipsis").frame(width: 27, height: 28)
                    .background(soft, in: RoundedRectangle(cornerRadius: 8))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Session options")
        }.fixedSize()
    }
}

struct BoardFocusStrip: View {
    @ObservedObject var timer: FocusTimer
    let session: FocusSession
    let popOut: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: popOut) {
                HStack(spacing: 10) {
                    Image(systemName: session.symbol).foregroundStyle(coral)
                        .frame(width: 30, height: 30).background(coral.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.status).font(.caption).foregroundStyle(muted)
                        Text(session.title).font(.callout.weight(.semibold)).lineLimit(1)
                    }
                }
            }.buttonStyle(.plain).help("Open focus window")
            Spacer(minLength: 0)
            Text(timer.countdown).font(.system(size: 21, weight: .medium, design: .rounded)).monospacedDigit()
                .accessibilityLabel(session.clockLabel(at: timer.now) + " " + timer.countdown)
            FocusActions(timer: timer, session: session, openPanel: popOut)
        }.padding(.horizontal, 12).padding(.vertical, 8)
            .background(coral.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct FocusControls: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var timer: FocusTimer
    @State private var details = false

    var body: some View {
        if let session = timer.log.session {
            let task = planner.active.first { $0.id == session.taskID }
            let accent = session.phase == .focus ? coral : Color.indigo
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(session.status, systemImage: session.symbol)
                        .font(.caption.weight(.semibold)).foregroundStyle(ink)
                        .padding(.horizontal, 9).padding(.vertical, 5).background(accent.opacity(0.15), in: Capsule())
                    Spacer()
                    if let task, !task.folder.isEmpty {
                        Text(task.folder).lineLimit(1).font(.caption.weight(.medium)).foregroundStyle(muted)
                    }
                }
                Text(task?.title ?? session.title).font(.system(size: 22, weight: .semibold)).tracking(-0.5)
                    .lineLimit(2).help(task?.title ?? session.title)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(timer.countdown).font(.system(size: 46, weight: .medium, design: .rounded))
                        .monospacedDigit().tracking(-1.6)
                    Text(session.clockLabel(at: timer.now)).font(.callout).foregroundStyle(muted)
                }.accessibilityElement(children: .combine)
                if session.duration > 0 {
                    ProgressView(value: session.duration - session.secondsLeft(at: timer.now), total: session.duration)
                        .tint(accent).accessibilityLabel("Session progress")
                }
                HStack {
                    FocusActions(timer: timer, session: session)
                    if session.phase == .focus {
                        Button("Break") { timer.takeBreak() }.buttonStyle(PlannerActionStyle()).accessibilityIdentifier("focus-break")
                    } else if let task, !task.completed {
                        Button("Focus") { planner.beginTaskFocus(task) }.buttonStyle(.borderless)
                    }
                    Spacer(minLength: 0)
                    if let task {
                        Button { details = true } label: {
                            Image(systemName: "list.bullet.clipboard").frame(width: 30, height: 30)
                        }.buttonStyle(.plain).help("Notes and subtasks").accessibilityLabel("Notes and subtasks")
                            .popover(isPresented: $details) { FocusTaskDetails(item: task).id(task.id) }
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(LinearGradient(colors: [accent.opacity(0.14), soft.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }.overlay {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(accent.opacity(0.21)).allowsHitTesting(false)
                }
        }
    }
}

struct FloatingTaskFocus: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var timer: FocusTimer
    @Environment(\.openWindow) private var openWindow
    @State private var compact = false
    @State private var adding = false
    @State private var draft = ""

    var body: some View {
        Group {
            if compact { compactBar }
            else { expanded }
        }.padding(compact ? 8 : 14).frame(width: compact ? 310 : 372, alignment: .leading)
            .modifier(PlannerSurface())
    }

    private var expanded: some View {
        let today = planner.boardTasks(in: planner.boardList).filter { PlanningLane.lane(for: $0, on: .now) == .today }
        let upcoming = today.filter { !$0.completed && $0.id != timer.log.session?.taskID }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Menu {
                    Button("All lists") { planner.boardList = nil }
                    ForEach(planner.folderNames, id: \.self) { name in Button(name) { planner.boardList = name } }
                } label: { Label(planner.boardList.map { "Today · " + $0 } ?? "Today", systemImage: "sun.max").lineLimit(1) }
                    .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true).help("Choose focus list")
                Spacer()
                if !today.isEmpty {
                    Text("\(today.filter(\.completed).count)/\(today.count) done").font(.caption.monospacedDigit()).foregroundStyle(muted).fixedSize()
                }
                resizeControl
            }
            FocusControls(timer: timer)
            if !upcoming.isEmpty {
                Text("Up next").font(.headline)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(upcoming) { task in
                            HStack(spacing: 8) {
                                Text(task.title).font(.callout).lineLimit(2)
                                Spacer()
                                if let minutes = task.estimatedMinutes { Text(plannerDuration(minutes: minutes)).font(.caption).foregroundStyle(muted) }
                                ToolButton(icon: "play.fill", hint: "Start " + task.title) {
                                    planner.beginTaskFocus(task)
                                }
                            }.frame(height: 40)
                        }
                    }
                }.frame(height: CGFloat(min(3, upcoming.count)) * 40)
            } else if timer.log.session == nil {
                Text("No tasks left for today").font(.headline).padding(.vertical, 12)
            }
            Divider()
            if adding {
                BacklogEntry(text: $draft, autofocus: true, folder: planner.boardList ?? "", lane: .today) { _ in adding = false }
            } else {
                HStack {
                    Button { adding = true } label: { Label("Add task", systemImage: "plus") }
                    Spacer()
                    Button { planner.navigate(.plan); openWindow(id: "main") } label: {
                        Label("Task board", systemImage: "arrow.up.right")
                    }
                }.buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(muted)
            }
        }
    }

    private var compactBar: some View {
        HStack(spacing: 6) {
            if let session = timer.log.session {
                Image(systemName: session.symbol).foregroundStyle(coral)
                Text(session.title).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(timer.countdown).monospacedDigit().font(.callout.weight(.semibold))
                ToolButton(icon: session.deadline == nil ? "play.fill" : "pause.fill", hint: session.deadline == nil ? "Resume" : "Pause") { timer.togglePause() }
                if let task = planner.active.first(where: { $0.id == session.taskID && !$0.completed && !$0.readOnly }) {
                    ToolButton(icon: "checkmark", hint: "Mark done") { planner.toggle(task, selectSaved: false) }
                }
            } else { Text("Focus").font(.headline); Spacer() }
            resizeControl
        }
    }

    private var resizeControl: some View {
        ToolButton(icon: compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                   hint: compact ? "Expand focus panel" : "Shrink focus panel") { compact.toggle() }
            .accessibilityIdentifier("toggle-focus-size")
    }
}
