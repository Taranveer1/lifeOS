import SwiftUI
import Combine

enum FocusPhase: String, Codable {
    case focus = "Focus", shortBreak = "Short break", longBreak = "Long break"
}

struct FocusSession: Codable {
    var taskID: UUID?
    var title: String
    var phase: FocusPhase
    var duration: TimeInterval
    var remaining: TimeInterval
    var deadline: Date?

    func secondsLeft(at date: Date) -> TimeInterval {
        min(duration, max(0, deadline?.timeIntervalSince(date) ?? remaining))
    }
}

struct FocusLog: Codable {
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
        log.session = FocusSession(taskID: task?.id, title: task?.title ?? "Personal focus", phase: .focus, duration: seconds,
                                   remaining: seconds, deadline: date.addingTimeInterval(seconds))
        persist()
    }

    func advance(to date: Date) {
        now = date
        guard var session = log.session, let deadline = session.deadline, deadline <= date else { return }
        if session.phase == .focus {
            if let taskID = session.taskID { log.seconds[taskID, default: 0] += session.duration }
            log.rounds = (log.rounds + 1) % 4
            session.phase = log.rounds == 0 ? .longBreak : .shortBreak
            session.duration = Double((log.rounds == 0 ? log.longMinutes : log.shortMinutes) * 60)
            session.remaining = session.duration
            session.deadline = deadline.addingTimeInterval(session.duration)
            log.session = session.deadline! > date ? session : nil
        } else {
            log.session = nil
        }
        persist()
    }

    func togglePause(at date: Date = .now) {
        advance(to: date)
        guard var session = log.session else { return }
        if session.deadline != nil {
            session.remaining = session.secondsLeft(at: date)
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
        if session.phase == .focus, let taskID = session.taskID {
            log.seconds[taskID, default: 0] += session.duration - session.secondsLeft(at: date)
        }
        log.session = nil
        persist()
    }

    var countdown: String {
        let seconds = Int(ceil(log.session?.secondsLeft(at: now) ?? 0))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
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
            Text("\(minutes) min").font(.callout.weight(.medium).monospacedDigit())
        }
    }
}

struct FocusControls: View {
    @ObservedObject var timer: FocusTimer
    var body: some View {
        if let session = timer.log.session {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(session.phase.rawValue, systemImage: session.phase == .focus ? "timer" : "cup.and.saucer")
                    Spacer()
                    Text(timer.countdown).font(.title2.bold().monospacedDigit())
                }.foregroundStyle(coral)
                Text(session.title).font(.headline).lineLimit(2)
                ProgressView(value: session.duration - session.secondsLeft(at: timer.now), total: session.duration)
                    .tint(coral).accessibilityLabel("Elapsed " + session.phase.rawValue)
                HStack {
                    Button { timer.togglePause() } label: {
                        Label(session.deadline == nil ? "Resume" : "Pause", systemImage: session.deadline == nil ? "play.fill" : "pause.fill")
                    }.controlSize(.small)
                    Spacer()
                    Button(session.phase == .focus ? "End focus" : "End break") { timer.end() }.buttonStyle(.plain).font(.caption)
                }
            }.padding(12).background(soft, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct FocusButton: View {
    @ObservedObject var timer: FocusTimer
    let task: Item
    var compact = false
    var minutesAvailable: Int?
    var body: some View {
        let running = timer.log.session != nil
        Button { timer.start(task, within: minutesAvailable) } label: {
            if compact { Image(systemName: "timer") } else { Label("Start Pomodoro", systemImage: "timer") }
        }.disabled(running).help(running ? "A timer is already active" : "Start a \(min(timer.log.focusMinutes, minutesAvailable ?? timer.log.focusMinutes))-minute focus on " + task.title)
        .accessibilityLabel("Start Pomodoro on " + task.title)
    }
}

struct FocusPreferences: View {
    @ObservedObject var timer: FocusTimer
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([FocusPhase.focus, .shortBreak, .longBreak], id: \.self) { phase in
                let minutes = phase == .focus ? timer.log.focusMinutes : phase == .shortBreak ? timer.log.shortMinutes : timer.log.longMinutes
                Stepper(value: Binding(get: { minutes }, set: { timer.configure(phase, minutes: $0) }), in: 1...180) {
                    LabeledContent(phase.rawValue, value: "\(minutes) min")
                }
            }
            Text("A long break follows every fourth completed focus round.").font(.callout).foregroundStyle(muted)
        }
    }
}

struct TaskFocusDetail: View {
    @ObservedObject var timer: FocusTimer
    let task: Item
    @State private var hovering = false

    var body: some View {
        let seconds = timer.log.seconds[task.id] ?? 0
        if timer.log.session?.taskID == task.id || (!task.completed && !task.deleted) || seconds > 0 {
            VStack(alignment: .leading, spacing: 8) {
                if let session = timer.log.session, session.taskID == task.id {
                    activeSession(session)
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
        let detail = occupied ? "Another timer is in use" : "\(timer.log.focusMinutes) min focus session"
        let caption = VStack(alignment: .leading, spacing: 3) {
            Text("Start Pomodoro").font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
        }
        let play = Image(systemName: "play.fill").font(.system(size: 11, weight: .heavy))
            .foregroundStyle(occupied ? .white.opacity(0.68) : shell)
            .frame(width: 28, height: 28)
            .background(occupied ? Color.white.opacity(0.14) : coral, in: Circle())
        return Button { timer.start(task) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    Image(systemName: "timer").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(occupied ? .white.opacity(0.68) : Color(red: 1, green: 0.62, blue: 0.48))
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
            .foregroundStyle(.white)
            .background(cardSurface(highlighted: hovering && !occupied))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain).disabled(occupied)
        .onHover { hovering = $0 }
        .accessibilityLabel("Start Pomodoro on " + task.title).accessibilityValue(detail)
        .help(timer.log.session.map { "Timer in use: " + $0.title } ?? "Start a \(timer.log.focusMinutes)-minute focus session")
    }

    private func activeSession(_ session: FocusSession) -> some View {
        let paused = session.deadline == nil
        let fraction = session.secondsLeft(at: timer.now) / max(1, session.duration)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(coral, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: session.phase == .focus ? "timer" : "cup.and.saucer")
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(width: 32, height: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(paused ? session.phase.rawValue + " paused" : session.phase.rawValue)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                    Text(timer.countdown).font(.system(size: 24, weight: .semibold).monospacedDigit())
                }
            }.accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                Button { timer.togglePause() } label: {
                    Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                        .padding(.horizontal, 10).frame(minHeight: 28)
                        .foregroundStyle(shell).background(coral, in: Capsule())
                }
                Button { timer.end() } label: {
                    Text(session.phase == .focus ? "End focus" : "End break")
                        .padding(.horizontal, 8).frame(minHeight: 28)
                        .background(.white.opacity(0.11), in: Capsule())
                }
            }.font(.system(size: 11, weight: .semibold)).buttonStyle(.plain)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white).background(cardSurface(highlighted: false))
    }

    private func cardSurface(highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(Color(white: highlighted ? 0.18 : 0.13))
            .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.09)) }
    }
}
