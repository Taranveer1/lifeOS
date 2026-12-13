import SwiftUI

extension PlanningLane {
    static func lane(for item: Item, on day: Date) -> Self {
        lane(plannedDay: item.plannedDay, date: item.date, placement: item.boardPlacement, on: day)
    }
}

private enum MatrixPriority: String, CaseIterable {
    case first = "Do ASAP", later = "Do later today", week = "Do midweek", last = "Leave till end"
    var lane: PlanningLane {
        switch self { case .first, .later: .today; case .week: .week; case .last: .backlog }
    }
    func placement(on day: Date) -> BoardPlacement {
        switch self { case .first: .todayFirst; case .later: .todayLater
        case .week: .week(Item.dayKey(PlanningLane.weekStart(day))); case .last: .backlog }
    }
    func matches(_ item: Item, on day: Date) -> Bool {
        if case .week = item.boardPlacement { return self == .week }
        return item.boardPlacement == placement(on: day)
    }
}

private let boardLane = adaptive(NSColor(white: 0.955, alpha: 1), NSColor(white: 0.145, alpha: 1))
private let boardCard = adaptive(.white, NSColor(white: 0.20, alpha: 1))

struct BoardTaskFilter {
    enum Dates: String, CaseIterable { case any = "Dates", none = "No due date", late = "Overdue", today = "Due today", future = "Upcoming" }
    enum Estimate: String, CaseIterable { case any = "Est. time", none = "No estimate", short = "Up to 30 min", medium = "31–60 min", long = "Over 60 min" }
    var text = ""
    var date = Dates.any
    var estimate = Estimate.any
    var isEmpty: Bool { text.isEmpty && date == .any && estimate == .any }
    func includes(_ task: Item, now: Date, calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        let due = task.date.map(calendar.startOfDay)
        let dateOK = switch date {
        case .any: true
        case .none: due == nil
        case .late: due.map { $0 < today } == true
        case .today: due == today
        case .future: due.map { $0 > today } == true
        }
        guard dateOK else { return false }
        switch estimate {
        case .any: return true
        case .none: return task.estimatedMinutes == nil
        case .short: return task.estimatedMinutes.map { (1...30).contains($0) } == true
        case .medium: return task.estimatedMinutes.map { (31...60).contains($0) } == true
        case .long: return task.estimatedMinutes.map { $0 > 60 } == true
        }
    }
}

struct TaskPlanningBoard: View {
    @EnvironmentObject private var planner: Planner
    let timer: FocusTimer
    @State private var currentSession: FocusSession?
    @Environment(\.openWindow) private var openWindow
    @Binding var draft: String
    @State private var span = 7
    var filter = BoardTaskFilter()
    @Binding var boardView: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var collapsed: Set<String> = []
    @State private var compactLane = PlanningLane.backlog.rawValue
    @State private var dropLane: String?
    private var motion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.18) }
    @State private var composerLane: PlanningLane?
    @State private var hiddenGroups: Set<PlanningLane> = []
    @State private var captureLane: PlanningLane?
    @State private var laneDrafts: [PlanningLane: String] = [:]
    @State private var revealedTask: UUID?
    @State private var insertionTarget: UUID?
    @State private var reviewQueue: [UUID] = []
    @State private var foldedDates: Set<Date> = []
    @State private var sessionHistory: UUID?
    @State private var doneExpanded = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let tasks = planner.boardTasks(in: planner.boardList).filter { (filter.text.isEmpty || planner.matches($0, filter.text)) && filter.includes($0, now: context.date) }
            let done = tasks.filter(\.completed)
            let weekStart = PlanningLane.weekStart(context.date)
            let doneToday = done.filter { $0.completedAt.map(Calendar.current.isDateInToday) == true }.count
            let doneWeek = done.filter { $0.completedAt.map(PlanningLane.weekStart) == weekStart }.count
            let lanes = Dictionary(grouping: tasks.filter { !$0.completed }) { PlanningLane.lane(for: $0, on: context.date) }
            VStack(alignment: .leading, spacing: 12) {
                if boardView == "Matrix" {
                    matrix(tasks.filter { !$0.completed }, day: context.date)
                } else if boardView == "Calendar" {
                    scheduled(tasks.filter { !$0.completed })
                } else {
                    GeometryReader { geometry in
                        if geometry.size.width < 610 {
                            VStack(spacing: 10) {
                                PlannerTabs(label: "Column", choices: PlanningLane.allCases.map(\.rawValue) + ["Done"], selection: $compactLane)
                                if let lane = PlanningLane(rawValue: compactLane) {
                                    column(lane, items: lanes[lane] ?? [], completed: lane == .today ? doneToday : doneWeek, canCollapse: false)
                                } else { doneColumn(done, canCollapse: false) }
                            }
                        } else {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(PlanningLane.allCases, id: \.self) { lane in
                                    if collapsed.contains(lane.rawValue) {
                                        collapsedColumn(lane.rawValue, count: lanes[lane]?.count ?? 0)
                                    } else { column(lane, items: lanes[lane] ?? [], completed: lane == .today ? doneToday : doneWeek, canCollapse: true) }
                                }
                                if collapsed.contains("Done") { collapsedColumn("Done", count: done.count) }
                                else { doneColumn(done, canCollapse: true) }
                            }
                        }
                    }
                }
                let nextTask = lanes[.today]?.first ?? lanes[.week]?.first ?? lanes[.backlog]?.first
                if let currentSession {
                    BoardFocusStrip(timer: timer, session: currentSession) { openWindow(id: "task-focus") }
                } else {
                    HStack(spacing: 12) {
                        Spacer()
                        Button { planner.chat.context = planner.boardList == nil ? "Today" : "Current list"; planner.openRail(.assistant) } label: { Label("Ask anything", systemImage: "sparkles") }.buttonStyle(PlannerActionStyle())
                        Menu {
                            Toggle("Pomodoro intervals", isOn: Binding(get: { timer.boardPomodoro }, set: { timer.boardPomodoro = $0 }))

                        } label: { Label("Options", systemImage: "slider.horizontal.3") }.fixedSize()
                        Button { if let nextTask { start(nextTask) } } label: {
                            Label("Start focus", systemImage: "play.fill").font(.callout.weight(.semibold))
                                .padding(.horizontal, 17).frame(height: 34)
                                .foregroundStyle(Color.black).background(primaryActionFill, in: Capsule())
                        }.buttonStyle(.plain).disabled(timer.log.session != nil || nextTask == nil)
                            .opacity(timer.log.session != nil || nextTask == nil ? 0.45 : 1)
                            .help(nextTask.map { "Start " + $0.title } ?? "Add a task to start focus")
                        Spacer()
                    }.buttonStyle(.borderless).frame(minHeight: 36)
                }

            }.padding(.horizontal, 20).padding(.bottom, 12)
        }.onChange(of: planner.backlogCapture, initial: true) { _, requested in
            if requested {
                hiddenGroups.remove(.backlog); boardView = "Board"; compactLane = PlanningLane.backlog.rawValue
                collapsed.remove(PlanningLane.backlog.rawValue); captureLane = .backlog
            }
        }.onReceive(timer.$log.map(\.session).removeDuplicates()) { currentSession = $0 }
    }

    private func collapsedColumn(_ title: String, count: Int) -> some View {
        Button { withAnimation(motion) { _ = collapsed.remove(title) } } label: {
            VStack {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                Text(title).font(.callout.weight(.medium)).fixedSize().rotationEffect(.degrees(90)).frame(width: 24, height: 70)
                Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(muted)
                Spacer()
            }.padding(6).frame(width: 38).frame(maxHeight: .infinity).background(boardLane, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityLabel("Expand " + title)
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(dropLane == title ? Color.mint : .clear, lineWidth: 2).allowsHitTesting(false) }
            .dropDestination(for: String.self) { values, _ in
                guard let id = values.first.flatMap(UUID.init(uuidString:)),
                      let task = planner.boardTasks(in: planner.boardList).first(where: { $0.id == id && !$0.completed }) else { return false }
                if let lane = PlanningLane(rawValue: title) { return move(task, to: lane) }
                guard !task.readOnly else { return false }
                planner.toggle(task, selectSaved: false)
                return true
            } isTargeted: { targeted in
                if targeted { dropLane = title } else if dropLane == title { dropLane = nil }
            }
    }

    private func doneColumn(_ items: [Item], canCollapse: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Done · " + String(items.count), systemImage: "checkmark.circle").font(.headline)
                Spacer()
                if canCollapse { Button { withAnimation(motion) { _ = collapsed.insert("Done") } } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }.buttonStyle(.plain).accessibilityLabel("Collapse Done") }
            }
            ScrollView { LazyVStack(alignment: .leading, spacing: 6) {
                let sorted = items.sorted { ($0.completedAt ?? $0.modified) > ($1.completedAt ?? $1.modified) }
                let groups = Dictionary(grouping: sorted) { Calendar.current.startOfDay(for: $0.completedAt ?? $0.modified) }
                let days = groups.keys.sorted(by: >)
                ForEach(Array(days.prefix(doneExpanded ? days.count : 5)), id: \.self) { date in
                    let batch = groups[date] ?? []
                    Button {
                        if foldedDates.contains(date) { foldedDates.remove(date) } else { foldedDates.insert(date) }
                    } label: {
                        HStack {
                            Image(systemName: foldedDates.contains(date) ? "chevron.right" : "chevron.down")
                            Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            Spacer(); Text(String(batch.count))
                        }.font(.caption.bold()).foregroundStyle(muted)
                    }.buttonStyle(.plain)
                    ForEach(foldedDates.contains(date) ? [] : batch) { item in
                        HStack(spacing: 7) {
                            Button { planner.toggle(item, selectSaved: false) } label: { Image(systemName: "checkmark.square.fill").foregroundStyle(coral) }
                                .disabled(item.readOnly).accessibilityLabel("Reopen " + item.title)
                            Button { planner.select(item.id) } label: { Text(item.title).font(.system(size: 15, weight: .medium)).strikethrough().lineLimit(2).frame(maxWidth: .infinity, alignment: .leading) }
                            Button { sessionHistory = item.id } label: { Image(systemName: "clock.arrow.circlepath").foregroundStyle(muted) }
                                .accessibilityLabel("Focus sessions for " + item.title)
                                .popover(isPresented: Binding(get: { sessionHistory == item.id }, set: { if !$0 { sessionHistory = nil } })) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Focus sessions").font(.headline)
                                        let sessions = (timer.log.sessions ?? []).filter { $0.taskID == item.id && $0.phase == .focus }
                                        if sessions.isEmpty { Text("No recorded focus sessions").foregroundStyle(muted) }
                                        ScrollView {
                                            ForEach(sessions.reversed()) { session in
                                                LabeledContent(session.started.formatted(date: .abbreviated, time: .shortened), value: Duration.seconds(Int(session.seconds)).formatted())
                                            }
                                        }.frame(maxHeight: sessions.isEmpty ? 0 : 160)
                                    }.padding(14).frame(width: 275)
                                }
                        }.buttonStyle(.plain).padding(14).background(boardCard, in: RoundedRectangle(cornerRadius: 8))
                            .contextMenu { Button("Archive task") { planner.archive(item) } }
                    }
                }
                if days.count > 5 { Button(doneExpanded ? "Show fewer" : "Show all") { doneExpanded.toggle() }.buttonStyle(.link) }
            } }
        }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(boardLane, in: RoundedRectangle(cornerRadius: 12))
            .dropDestination(for: String.self) { values, _ in
                guard let id = values.first.flatMap(UUID.init(uuidString:)),
                      let task = planner.boardTasks(in: planner.boardList).first(where: { $0.id == id }),
                      !task.completed, !task.readOnly else { return false }
                planner.toggle(task, selectSaved: false)
                return true
            }
    }

    private func matrix(_ items: [Item], day: Date) -> some View {
        let unsorted = items.filter { $0.boardPlacement == nil }
        let pending = reviewQueue.compactMap { id in items.first { $0.id == id && !$0.readOnly } }
        let reviewItems = pending.isEmpty ? unsorted.filter { !$0.readOnly } : pending
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Matrix review").font(.headline)
                    Spacer()
                    Button("Re-review all tasks") { reviewQueue = items.filter { !$0.readOnly }.map(\.id) }.disabled(items.allSatisfy(\.readOnly))
                }
                if let item = reviewItems.first {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(reviewItems.count) to review").font(.caption).foregroundStyle(muted)
                        Text(item.title).font(.title3.weight(.medium))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))]) {
                            ForEach(MatrixPriority.allCases, id: \.self) { priority in
                                Button(priority.rawValue) { if prioritize(item.id, as: priority, day: day) { reviewQueue.removeAll { $0 == item.id } } }.buttonStyle(PlannerActionStyle())
                            }
                        }
                    }.padding(14).background(boardLane, in: RoundedRectangle(cornerRadius: 12))
                }
                if unsorted.contains(where: \.readOnly) {
                    ForEach(unsorted.filter(\.readOnly)) { item in matrixRow(item, day: day) }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                    ForEach(MatrixPriority.allCases, id: \.self) { priority in
                        let bucket = items.filter { priority.matches($0, on: day) }
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(priority.rawValue).font(.headline); Spacer()
                                Button("Review") { reviewQueue = bucket.filter { !$0.readOnly }.map(\.id) }.disabled(bucket.allSatisfy(\.readOnly))
                            }
                            Text(priority.lane.rawValue + " · " + String(bucket.count)).font(.caption).foregroundStyle(muted)
                            ForEach(bucket) { item in matrixRow(item, day: day) }
                        }.padding(12).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                            .background(soft, in: RoundedRectangle(cornerRadius: 10))
                            .dropDestination(for: String.self) { identifiers, _ in
                                guard let id = identifiers.first.flatMap(UUID.init(uuidString:)), items.contains(where: { $0.id == id }) else { return false }
                                return prioritize(id, as: priority, day: day)
                            }
                    }
                }
            }
        }
    }

    private func matrixRow(_ item: Item, day: Date) -> some View {
        HStack {
            Button(item.title) { planner.select(item.id) }.buttonStyle(.plain)
            Spacer()
            Menu {
                ForEach(MatrixPriority.allCases, id: \.self) { priority in
                    Button(priority.rawValue) { _ = prioritize(item.id, as: priority, day: day) }
                }
            } label: { Image(systemName: "arrow.right.arrow.left") }.fixedSize().accessibilityLabel("Prioritize " + item.title)
        }.draggable(item.id.uuidString)
    }

    private func prioritize(_ id: UUID, as priority: MatrixPriority, day: Date) -> Bool {
        planner.setPlannedDay(priority.lane == .today ? Item.dayKey(day) : nil, for: id, placement: priority.placement(on: day))
    }

    private func scheduled(_ items: [Item]) -> some View {
        let ids = Set(items.map(\.id))
        let blocks = planner.active.filter { $0.workBlockFor.map(ids.contains) == true }
        let scheduledIDs = Set(blocks.compactMap(\.workBlockFor))
        let unscheduled = items.filter { $0.date == nil && !scheduledIDs.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(periodTitle).font(.headline)
                Spacer()
                Button { stepCalendar(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous period")
                Button("Today") { planner.day = .now }
                Button { stepCalendar(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next period")
                Picker("Calendar period", selection: $span) {
                    Text("Day").tag(1); Text("Week").tag(7); Text("Month").tag(0)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            GeometryReader { geometry in
                if geometry.size.width >= 700 {
                    HStack(alignment: .top, spacing: 12) {
                        ScrollView { unscheduledList(unscheduled) }
                            .padding(9).frame(width: 160).frame(maxHeight: .infinity)
                            .background(boardLane, in: RoundedRectangle(cornerRadius: 10))
                        CalendarPage(boardSpan: $span, boardItems: items + blocks)
                    }
                } else {
                    VStack(alignment: .leading) {
                        DisclosureGroup("Unscheduled · " + String(unscheduled.count)) {
                            ScrollView { unscheduledList(unscheduled) }.frame(maxHeight: 110)
                        }
                        CalendarPage(boardSpan: $span, boardItems: items + blocks)
                    }
                }
            }
        }
    }

    private func unscheduledList(_ items: [Item]) -> some View {
        LazyVStack(alignment: .leading, spacing: 7) {
            Text("Unscheduled").font(.headline).padding(.bottom, 3)
            if items.isEmpty { Text("No unscheduled tasks").font(.caption).foregroundStyle(muted) }
            ForEach([PlanningLane.today, .week, .backlog], id: \.self) { lane in
                let bucket = items.filter { PlanningLane.lane(for: $0, on: .now) == lane }
                if !bucket.isEmpty { Text(lane.rawValue + " · " + String(bucket.count)).font(.caption.bold()).foregroundStyle(muted) }
                ForEach(bucket) { item in
                Button { planner.select(item.id) } label: {
                    Text(item.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        .background(boardCard, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).draggable(item.id.uuidString).help("Drag to a calendar slot")
                }
            }
        }
    }

    private var periodTitle: String {
        let calendar = Calendar.current
        if span == 0 { return planner.day.formatted(.dateTime.month(.wide).year()) }
        if span == 7, let last = calendar.date(byAdding: .day, value: 6, to: PlanningLane.weekStart(planner.day)) {
            return PlanningLane.weekStart(planner.day).formatted(.dateTime.month(.abbreviated).day()) + " – " + last.formatted(.dateTime.month(.abbreviated).day().year())
        }
        return planner.day.formatted(.dateTime.month(.wide).day().year())
    }

    private func stepCalendar(_ direction: Int) {
        let unit: Calendar.Component = span == 0 ? .month : .day
        planner.day = Calendar.current.date(byAdding: unit, value: direction * max(1, span), to: planner.day) ?? planner.day
    }

    private func column(_ lane: PlanningLane, items: [Item], completed: Int, canCollapse: Bool) -> some View {
        let accent = coral
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text(lane.rawValue).font(.system(size: 14, weight: .semibold))

                Spacer(minLength: 0)
                if canCollapse {
                    Button { withAnimation(motion) { _ = collapsed.insert(lane.rawValue) } } label: { Image(systemName: "chevron.left.2").font(.caption2) }
                        .buttonStyle(.plain).accessibilityLabel("Collapse " + lane.rawValue)
                }
                Button { composerLane = lane } label: {
                    Image(systemName: "plus").frame(width: 22, height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(muted).help("Add task to " + lane.rawValue)
                    .accessibilityLabel("Add task to " + lane.rawValue).accessibilityIdentifier("lane-composer-" + lane.rawValue)
                    .popover(isPresented: Binding(get: { composerLane == lane }, set: { if !$0 { composerLane = nil } })) {
                        LaneTaskComposer(lane: lane, folder: planner.boardList ?? "") { task in
                            planner.prioritizeOnBoard(task.id); hiddenGroups.remove(lane); revealedTask = task.id; composerLane = nil
                        }
                    }
            }.padding(.vertical, 4)
            if lane != .backlog {
                HStack(spacing: 5) {
                    ProgressView(value: Double(completed), total: Double(max(1, items.count + completed))).tint(coral)
                    Text("\(completed)/\(items.count + completed) done").font(.caption2.monospacedDigit()).foregroundStyle(muted)
                }
            }
            Button {
                withAnimation(motion) { if hiddenGroups.contains(lane) { hiddenGroups.remove(lane) } else { hiddenGroups.insert(lane) } }
            } label: {
                HStack { Image(systemName: hiddenGroups.contains(lane) ? "chevron.right" : "chevron.down"); Text("Tasks · " + String(items.count)) }
                    .font(.caption.weight(.medium)).foregroundStyle(muted)
            }.buttonStyle(.plain)
            if captureLane == lane && lane == .backlog {
                BacklogEntry(text: $draft, autofocus: true, placeholder: "Task name", folder: planner.boardList ?? "", boardCapture: true) { revealedTask = $0.id }
                    .onExitCommand { captureLane = nil }
            } else if captureLane == lane {
                BacklogEntry(text: Binding(get: { laneDrafts[lane] ?? "" }, set: { laneDrafts[lane] = $0 }), autofocus: true, placeholder: "Task name", folder: planner.boardList ?? "", lane: lane) { revealedTask = $0.id }
                    .onExitCommand { captureLane = nil }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(hiddenGroups.contains(lane) ? [] : items) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 7) {
                                    Button { withAnimation(motion) { planner.toggle(item, selectSaved: false) } } label: {
                                        Image(systemName: "circle").font(.system(size: 15)).foregroundStyle(muted).frame(width: 20, height: 20)
                                    }.buttonStyle(.plain).disabled(item.readOnly).accessibilityLabel("Complete " + item.title)
                                    Button { compactLane = lane.rawValue; planner.select(item.id) } label: {
                                        Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                                    }.buttonStyle(.plain)
                                    Menu {
                                        ForEach(PlanningLane.allCases.filter { $0 != lane }, id: \.self) { target in
                                            Button("Move to " + target.rawValue) { move(item, to: target) }
                                        }
                                        if items.first?.id != item.id { Button("Move to top") { planner.prioritizeOnBoard(item.id) } }
                                        Button("Edit task…") { planner.edit(item) }.disabled(item.readOnly)
                                        Button("Archive task") { planner.archive(item) }
                                        Button("Mark done") { planner.toggle(item) }.disabled(item.readOnly)
                                    } label: { Image(systemName: "ellipsis.circle") }
                                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions for " + item.title)
                                }
                                HStack(spacing: 6) {
                                    if let due = item.date {
                                        Label(due.formatted(.dateTime.month(.abbreviated).day()), systemImage: "calendar")
                                    }
                                    if let estimate = item.estimatedMinutes {
                                        Label(plannerDuration(minutes: estimate), systemImage: "clock").font(.caption2).foregroundStyle(muted).fixedSize()
                                    }
                                }.font(.caption).foregroundStyle(muted).lineLimit(1)
                                HStack {
                                    if planner.boardList == nil { Text(item.folder).font(.caption).foregroundStyle(muted).lineLimit(1) }
                                    Spacer(minLength: 0)
                                    Button { start(item) } label: {
                                        Label(currentSession?.taskID == item.id ? (currentSession?.deadline == nil ? "Resume" : currentSession?.phase == .focus ? "Open timer" : "Start focus") : currentSession == nil ? "Start" : "Switch", systemImage: "play.fill")
                                            .font(.callout.weight(.semibold)).padding(.horizontal, 11).frame(height: 28)
                                            .background(coral.opacity(0.09), in: Capsule())
                                    }.buttonStyle(.plain).foregroundStyle(coral)
                                        .accessibilityIdentifier("board-start-" + item.id.uuidString)
                                }.padding(.leading, 2)
                            }.padding(14).background(boardCard, in: RoundedRectangle(cornerRadius: 9))
                                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(planner.selection == item.id ? coral : ink.opacity(0.10)).allowsHitTesting(false) }
                                .overlay(alignment: .top) {
                                    if insertionTarget == item.id { Capsule().fill(coral).frame(height: 2).offset(y: -3).allowsHitTesting(false) }
                                }
                                .id(item.id)
                                .draggable(item.id.uuidString)
                                .dropDestination(for: String.self) { values, _ in
                                    guard let id = values.first.flatMap(UUID.init(uuidString:)), id != item.id,
                                          let dragged = planner.boardTasks(in: planner.boardList).first(where: { $0.id == id && !$0.completed }) else { return false }
                                    if PlanningLane.lane(for: dragged, on: .now) != lane, !move(dragged, to: lane) { return false }
                                    planner.placeOnBoard(id, before: item.id, in: items)
                                    return true
                                } isTargeted: { targeted in
                                    if targeted { insertionTarget = item.id }
                                    else if insertionTarget == item.id { insertionTarget = nil }
                                }
                        }
                        if captureLane != lane {
                            Button { hiddenGroups.remove(lane); captureLane = lane } label: {
                                Label("Add task", systemImage: "plus").font(.callout.weight(.semibold))
                                    .padding(.horizontal, 10).frame(height: 28).background(soft, in: Capsule())
                            }.buttonStyle(.plain).padding(.top, 3)
                        }
                    }.padding(.horizontal, 1)
                }.scrollIndicators(.automatic)
                    .onChange(of: revealedTask, initial: true) { _, id in
                        guard let id, items.contains(where: { $0.id == id }) else { return }
                        withAnimation(motion) { proxy.scrollTo(id, anchor: .top) }
                    }
            }
        }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(boardLane, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if dropLane == lane.rawValue {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(accent, lineWidth: 2).allowsHitTesting(false)
                } else if lane == .today {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(LinearGradient(colors: [.purple.opacity(0.8), .blue.opacity(0.7), .mint.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: String.self) { values, _ in
                guard let value = values.first, let id = UUID(uuidString: value),
                      let item = planner.active.first(where: { $0.id == id && $0.kind == .task && !$0.completed }) else { return false }
                return withAnimation(motion) { move(item, to: lane) }
            } isTargeted: { targeted in
                if targeted { dropLane = lane.rawValue } else if dropLane == lane.rawValue { dropLane = nil }
            }
    }

    private func start(_ item: Item) {
        if planner.beginTaskFocus(item) { openWindow(id: "task-focus") }
    }

    @discardableResult private func move(_ item: Item, to lane: PlanningLane) -> Bool {
        switch lane {
        case .backlog: planner.setPlannedDay(nil, for: item.id, placement: .backlog)
        case .week: planner.setPlannedDay(nil, for: item.id, placement: .week(Item.dayKey(PlanningLane.weekStart(.now))))
        case .today: planner.planForToday(item)
        }
    }
}
