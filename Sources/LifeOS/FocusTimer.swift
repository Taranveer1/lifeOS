import SwiftUI
import Combine

enum FocusPhase: String, Codable {
    case focus = "Focus", shortBreak = "Short break", longBreak = "Long break"
}

enum TaskClock: String, Codable { case estimate, elapsed }

struct FocusSession: Codable, Equatable {
    var startedAt: Date?
    var taskClock: TaskClock?
    var taskID: UUID?
    var title: String
    var phase: FocusPhase
    var duration: TimeInterval
    var remaining: TimeInterval
    var deadline: Date?

    func balance(at date: Date) -> TimeInterval {
        deadline?.timeIntervalSince(date) ?? remaining
    }

    func clockText(at date: Date) -> String {
        let balance = balance(at: date)
        let overtime = taskClock == .estimate && balance < 0
        let seconds = taskClock == nil ? Int(ceil(secondsLeft(at: date))) :
            balance > 0 ? Int(ceil(balance)) : Int(abs(balance))
        return (overtime ? "+" : "") + String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func secondsLeft(at date: Date) -> TimeInterval {
        min(duration, max(0, deadline?.timeIntervalSince(date) ?? remaining))
    }
}

struct RecordedSession: Identifiable, Codable {
    var id = UUID()
    var taskID: UUID?
    let title: String
    let phase: FocusPhase
    let started: Date
    let ended: Date
    let seconds: TimeInterval
}

struct FocusLog: Codable {
    var sessions: [RecordedSession]?
    var session: FocusSession?
    var seconds: [UUID: TimeInterval] = [:]
    var rounds = 0
    var focusMinutes = 25
    var shortMinutes = 5
    var longMinutes = 15
}

@MainActor final class FocusTimer: ObservableObject {
    @Published private(set) var log: FocusLog
    @Published private(set) var now: Date
    private let defaults: UserDefaults
    private let key = "focus.local.v1"
    private var ticker: AnyCancellable?

    init(defaults: UserDefaults, now: Date = .now, ticking: Bool = true) {
        self.defaults = defaults
        self.now = now
        log = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FocusLog.self, from: $0) } ?? FocusLog()
        advance(to: now)
        if ticking {
            ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] date in
                guard let self, self.log.session?.deadline != nil else { return }
                self.advance(to: date)
            }
        }
    }

    func configure(_ phase: FocusPhase, minutes: Int) {
        let value = min(180, max(1, minutes))
        switch phase {
        case .focus: log.focusMinutes = value
        case .shortBreak: log.shortMinutes = value
        case .longBreak: log.longMinutes = value
        }
        persist()
    }

    func start(_ task: Item? = nil, within minutesAvailable: Int? = nil, at date: Date = .now) {
        advance(to: date)
        guard log.session == nil else { return }
        if let task, task.kind != .task || task.completed || task.deleted { return }
        let minutes = min(log.focusMinutes, minutesAvailable ?? log.focusMinutes)
        guard minutes > 0 else { return }
        let seconds = Double(minutes * 60)
        log.session = FocusSession(startedAt: date, taskID: task?.id, title: task?.title ?? "Personal focus", phase: .focus, duration: seconds,
                                   remaining: seconds, deadline: date.addingTimeInterval(seconds))
        if let task { openFocusLinks(task) }
        persist()
    }

    private func openFocusLinks(_ task: Item) {
        let approved = Set(defaults.stringArray(forKey: "focus.links." + task.id.uuidString) ?? [])
        for url in Set(task.referenceURLs ?? []) where approved.contains(url.absoluteString) && ["http", "https"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
        }
    }

    var boardPomodoro: Bool {
        get { defaults.object(forKey: "board.pomodoro") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "board.pomodoro") }
    }

    func startBoardTask(_ task: Item, at date: Date = .now) {
        advance(to: date)
        guard log.session == nil, task.kind == .task, !task.completed, !task.deleted else { return }
        if boardPomodoro { start(task, at: date); return }
        let duration = Double(max(0, task.estimatedMinutes ?? 0)) * 60
        now = date
        log.session = FocusSession(startedAt: date, taskClock: duration > 0 ? .estimate : .elapsed, taskID: task.id, title: task.title,
                                   phase: .focus, duration: duration, remaining: duration, deadline: date.addingTimeInterval(duration))
        openFocusLinks(task)
        persist()
    }

    func advance(to date: Date) {
        now = date
        guard var session = log.session, session.taskClock == nil, let deadline = session.deadline, deadline <= date else { return }
        record(session, seconds: session.duration, until: deadline)
        if session.phase == .focus {
            if let taskID = session.taskID { log.seconds[taskID, default: 0] += session.duration }
            log.rounds = (log.rounds + 1) % 4
            session.phase = log.rounds == 0 ? .longBreak : .shortBreak
            session.duration = Double((log.rounds == 0 ? log.longMinutes : log.shortMinutes) * 60)
            session.remaining = session.duration
            session.startedAt = deadline
            session.deadline = deadline.addingTimeInterval(session.duration)
            if let end = session.deadline, end <= date { record(session, seconds: session.duration, until: end) }
            log.session = session.deadline! > date ? session : nil
        } else {
            log.session = nil
        }
        persist()
    }

    func takeBreak(at date: Date = .now) {
        advance(to: date)
        guard let task = log.session, task.phase == .focus else { return }
        end(at: date)
        let duration = Double(log.shortMinutes * 60)
        log.session = FocusSession(startedAt: date, taskID: task.taskID, title: task.title, phase: .shortBreak,
                                   duration: duration, remaining: duration, deadline: date.addingTimeInterval(duration))
        persist()
    }

    func togglePause(at date: Date = .now) {
        advance(to: date)
        guard var session = log.session else { return }
        if session.deadline != nil {
            session.remaining = session.taskClock == nil ? session.secondsLeft(at: date) : session.balance(at: date)
            session.deadline = nil
        } else {
            session.deadline = date.addingTimeInterval(session.remaining)
        }
        log.session = session
        persist()
    }

    func end(at date: Date = .now) {
        advance(to: date)
        guard let session = log.session else { return }
        let duration = max(0, session.duration - (session.taskClock == nil ? session.secondsLeft(at: date) : session.balance(at: date)))
        record(session, seconds: duration, until: date)
        if session.phase == .focus, let taskID = session.taskID { log.seconds[taskID, default: 0] += duration }
        log.session = nil
        persist()
    }

    func mergeHistory(_ entries: [RecordedSession]) {
        var seen = Set((log.sessions ?? []).map(\.id))
        let new = entries.filter { seen.insert($0.id).inserted }
        guard !new.isEmpty else { return }
        log.sessions = (log.sessions ?? []) + new
        for entry in new where entry.phase == .focus {
            if let id = entry.taskID { log.seconds[id, default: 0] += entry.seconds }
        }
        persist()
    }

    private func record(_ session: FocusSession, seconds: TimeInterval, until end: Date) {
        guard seconds > 0 else { return }
        let entry = RecordedSession(taskID: session.taskID, title: session.title, phase: session.phase,
                                    started: session.startedAt ?? end.addingTimeInterval(-seconds), ended: end, seconds: seconds)
        if log.sessions == nil { log.sessions = [] }
        log.sessions?.append(entry)
    }

    var countdown: String {
        log.session?.clockText(at: now) ?? "0:00"
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(log) { defaults.set(data, forKey: key) }
    }
}

struct PomodoroButton: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var timer: FocusTimer
    @State private var showing = false
    @State private var chosenTask: UUID?

    var body: some View {
        Button {
            chosenTask = planner.selected.flatMap { $0.kind == .task && !$0.completed && !$0.deleted ? $0.id : nil }
            showing.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "timer")
                Text("Pomodoro")
                if timer.log.session != nil { Text(timer.countdown).monospacedDigit() }
            }
            .font(.caption.weight(.semibold)).foregroundStyle(coral)
            .padding(.horizontal, 10).frame(height: 28).background(coral.opacity(0.11), in: Capsule())
        }.buttonStyle(.plain).fixedSize().accessibilityLabel("Pomodoro").help("Start or manage a Pomodoro")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                popoverContent
            }
    }

    private var popoverContent: some View {
        let session = timer.log.session
        let tasks = planner.active.filter { $0.kind == .task && !$0.completed }
        let phaseColor = session?.phase == .focus || session == nil ? coral : Color.teal
        let fraction = session.map { $0.secondsLeft(at: timer.now) / max(1, $0.duration) } ?? 1
        return VStack(spacing: 15) {
            HStack {
                Label("Pomodoro", systemImage: "timer").font(.headline)
                Spacer()
                if session?.deadline == nil && session != nil {
                    Label("Paused", systemImage: "pause.fill").font(.caption).foregroundStyle(muted)
                }
            }
            ZStack {
                Circle().stroke(soft, lineWidth: 5)
                Circle().trim(from: 0, to: min(1, max(0, fraction)))
                    .stroke(phaseColor.opacity(session == nil ? 0.42 : 0.87), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text(session?.phase.rawValue ?? "Focus").font(.caption.weight(.medium)).foregroundStyle(muted)
                    Text(session == nil ? String(format: "%d:00", timer.log.focusMinutes) : timer.countdown)
                        .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(ink).minimumScaleFactor(0.8)
                }.padding(9)
            }.frame(width: 143, height: 143).accessibilityElement(children: .combine)
            if let session {
                Text(session.title).font(.callout.weight(.medium)).lineLimit(2)
                HStack(spacing: 8) {
                    Button { timer.togglePause() } label: {
                        Label(session.deadline == nil ? "Resume" : "Pause", systemImage: session.deadline == nil ? "play.fill" : "pause.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(PlannerActionStyle(primary: true))
                    Button(session.phase == .focus ? "End focus" : "End break") { timer.end() }.buttonStyle(PlannerActionStyle())
                }.controlSize(.large)
            } else {
                Picker("Task", selection: $chosenTask) {
                    Text("Personal focus").tag(UUID?.none)
                    ForEach(tasks) { task in Text(task.title).lineLimit(1).tag(Optional(task.id)) }
                }
                Button {
                    timer.start(tasks.first { $0.id == chosenTask })
                } label: {
                    Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(PlannerActionStyle(primary: true)).accessibilityLabel("Start Pomodoro")
            }
            Divider()
            HStack {
                duration("Focus", timer.log.focusMinutes)
                Spacer()
                duration("Short break", timer.log.shortMinutes)
                Spacer()
                duration("Long break", timer.log.longMinutes)
            }
        }.padding(18).frame(width: 310).modifier(PlannerSurface())
    }

    private func duration(_ name: String, _ minutes: Int) -> some View {
        VStack(spacing: 3) {
            Text(name).font(.caption).foregroundStyle(muted)
            Text(plannerDuration(minutes: minutes)).font(.callout.weight(.medium).monospacedDigit())
        }
    }
}

struct FocusButton: View {
    @ObservedObject var timer: FocusTimer
    let task: Item
    var compact = false
    @EnvironmentObject private var planner: Planner
    @Environment(\.openWindow) private var openWindow
    var showFocus: (() -> Void)?
    var body: some View {
        let current = timer.log.session
        let label = current?.taskID == task.id ? (current?.phase != .focus ? "Start focus" : current?.deadline == nil ? "Resume" : "Open timer") : current == nil ? "Start" : "Switch"
        Button {
            if planner.beginTaskFocus(task) {
                if let showFocus { showFocus() } else { openWindow(id: "task-focus") }
            }
        } label: {
            if compact { Image(systemName: "play.fill") }
            else { Label(label, systemImage: "play.fill").fixedSize() }
        }.accessibilityLabel(label + " " + task.title).help(label + " · " + task.title)
    }
}

struct FocusPreferences: View {
    @ObservedObject var timer: FocusTimer
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([FocusPhase.focus, .shortBreak, .longBreak], id: \.self) { phase in
                let minutes = phase == .focus ? timer.log.focusMinutes : phase == .shortBreak ? timer.log.shortMinutes : timer.log.longMinutes
                Stepper(value: Binding(get: { minutes }, set: { timer.configure(phase, minutes: $0) }), in: 1...180) {
                    LabeledContent(phase.rawValue, value: plannerDuration(minutes: minutes))
                }
            }
            Text("A long break follows every fourth completed focus round.").font(.callout).foregroundStyle(muted)
        }
    }
}

struct TaskFocusDetail: View {
    @ObservedObject var timer: FocusTimer
    let task: Item
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var planner: Planner
    @State private var hovering = false

    var body: some View {
        let seconds = timer.log.seconds[task.id] ?? 0
        if timer.log.session?.taskID == task.id || (!task.completed && !task.deleted) || seconds > 0 {
            VStack(alignment: .leading, spacing: 8) {
                if timer.log.session?.taskID == task.id {
                    FocusControls(timer: timer)
                } else if !task.completed && !task.deleted {
                    startButton
                }
                if seconds > 0 {
                    Label(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)) + " focused", systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var startButton: some View {
        let occupied = timer.log.session != nil
        let detail = occupied ? "Save current session and switch tasks" : timer.boardPomodoro ? "\(timer.log.focusMinutes) min focus session" : "Task timer"
        let caption = VStack(alignment: .leading, spacing: 3) {
            Text(occupied ? "Switch to this task" : timer.boardPomodoro ? "Start Pomodoro" : "Start focus").font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(muted)
        }
        let play = Image(systemName: "play.fill").font(.system(size: 11, weight: .heavy))
            .foregroundStyle(shell)
            .frame(width: 28, height: 28)
            .background(primaryActionFill, in: Circle())
        return Button { if planner.beginTaskFocus(task) { openWindow(id: "task-focus") } } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Image(systemName: "timer").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(coral)
                    caption.fixedSize()
                    Spacer(minLength: 0)
                    play
                }
                HStack(spacing: 6) {
                    caption.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    play
                }
            }
            .padding(.vertical, 13).padding(.horizontal, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(ink)
            .background(cardSurface(highlighted: hovering))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Start Pomodoro on " + task.title).accessibilityValue(detail)
        .help(detail)
    }

    private func cardSurface(highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(highlighted ? coral.opacity(0.13) : soft)
            .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ink.opacity(0.08)) }
    }
}
