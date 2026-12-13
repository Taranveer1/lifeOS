import SwiftUI

enum LifeTab: Hashable { case home, tasks, shield, food, activity }

struct LifeHome: View {
    @EnvironmentObject private var journal: Journal
    @EnvironmentObject private var health: ActivityStore
    @EnvironmentObject private var board: PhoneTasks
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var tab: LifeTab
    @Binding var planSection: String
    @Binding var fitnessSection: String
    var openCoach: () -> Void = {}
    @State private var workout: PlanBlock?
    @State private var adding = false

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                let day = tick.date
                let due = journal.ordered(board.today(on: day))
                let hasFocus = journal.data.focusTimer != nil || due.contains { !$0.waiting }
                let session = journal.sessions.first {
                    $0.sport != .focus && !$0.completed && $0.end > day
                        && Calendar.current.isDate($0.start, inSameDayAs: day)
                }

                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 12) {
                        PageTitle(brand: day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), title: "Today")
                        if typeSize.isAccessibilitySize {
                            ScreenTimeLink { tab = .shield }.labelStyle(.iconOnly)
                        } else {
                            ScreenTimeLink { tab = .shield }
                        }
                    }


                    if hasFocus {
                        FocusPanel()
                    } else if let session {
                        dayCard(day: day, session: session)
                    } else if board.ready && board.issue == nil {
                        dayCard(day: day, session: nil)
                    }

                    glanceStrip(day: day, dueCount: due.count)
                    if board.mirror.status == "Paused" { Text("Task sync paused · showing local tasks").font(.caption) }
                    if hasFocus, let session {
                        Button { workout = session } label: {
                            HStack(spacing: 12) {
                                Image(systemName: session.sport.symbol)
                                    .font(.title3).foregroundStyle(Ink.signal)
                                    .frame(width: 38, height: 38)
                                    .background(Ink.raised, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(session.title).font(.headline)
                                    Text(sessionTime(session)).font(.subheadline).foregroundStyle(Ink.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Ink.muted)
                            }.panel()
                        }.buttonStyle(.plain)
                    }
                    if hasFocus || session != nil || !due.isEmpty || !board.ready || board.issue != nil {
                        taskList(due, day: day)
                    }
                    if health.requested || session != nil { PerformancePanel(day: day) }
                    foodJournal(day: day)
                    if !health.requested && session == nil { PerformancePanel(day: day) }
                    DisclosureGroup("Daily insights") {
                        LifeOSBriefCard(onAsk: openCoach)
                        weekReview(ending: day)
                    }.panel()
                    Button { tab = .shield } label: { BudgetSummary(now: day) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("today-screen-budget")
                    NotificationAccess(onboarding: true)
                }.pageStyle()
            }
            .frame(maxWidth: .infinity)
        }
        .background(Ink.paper).foregroundStyle(Ink.text)
        .sheet(item: $workout) { BlockDetail(block: $0) }
        .sheet(isPresented: $adding) { CaptureTaskSheet() }
        .refreshable { await board.refresh(); await health.refresh() }
    }

    private func weekReview(ending day: Date) -> some View {
        let cal = Calendar.current
        let days = (-6...0).compactMap { cal.date(byAdding: .day, value: $0, to: cal.startOfDay(for: day)) }
        let start = days.first ?? day
        let sessions = journal.sessions.filter { $0.sport != .focus && $0.start >= start && $0.start <= day }
        let totals = days.map { LoggedEnergy(journal.entries(on: $0)) }
        let logged = totals.filter { $0.calories != nil || $0.isPartial }.count
        let minutes = (journal.data.focusLog ?? []).filter { $0.completedAt >= start && $0.completedAt <= day }
            .reduce(0) { $0 + $1.minutes }
        return VStack(alignment: .leading, spacing: 8) {
            Kicker("Last 7 days").foregroundStyle(Ink.muted)
            LabeledContent("Focus on iPhone", value: ActivityStore.duration(minutes))
            LabeledContent("Training completed", value: "\(sessions.filter(\.completed).count) of \(sessions.count)")
            LabeledContent("Food logged", value: "\(logged) of 7 days")
            if totals.contains(where: \.isPartial) {
                Text("Some meals are missing calories.").foregroundStyle(Ink.muted)
            }
        }.font(.subheadline).padding(.top, 10)
    }

    private func sessionTime(_ session: PlanBlock) -> String {
        "\(session.start.formatted(date: .omitted, time: .shortened)) · \(ActivityStore.duration(Double(session.minutes)))"
    }

    private func openBoard() {
        planSection = "Tasks"
        tab = .tasks
    }

    private func dayCard(day: Date, session: PlanBlock?) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    Label {
                        Kicker(session == nil ? "Daily focus" : "Next workout")
                    } icon: {
                        Image(systemName: session?.sport.symbol ?? "scope").font(.subheadline)
                    }.foregroundStyle(Ink.heroAccent)
                    Text(session?.title ?? (board.tasks.isEmpty ? "Plan your first task" : "Nothing left on today’s list"))
                        .font(.system(.title, design: .serif).weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let session {
                        Text(sessionTime(session)).font(.subheadline).foregroundStyle(Ink.onHero.opacity(0.78))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize { DayClock(date: session?.start ?? day) }
            }
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 16))
            actions { dayActions(for: session) }
        }
        .heroSurface(cornerRadius: 20)
    }

    @ViewBuilder private func dayActions(for session: PlanBlock?) -> some View {
        Button {
            if let session { workout = session } else { adding = true }
        } label: {
            Label(session == nil ? "Add a task" : "View workout",
                  systemImage: session == nil ? "plus" : "arrow.up.right")
                .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(Ink.hero).background(Ink.heroAccent, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(session == nil ? "Add today’s task" : "View workout")
        if session == nil {
            Button(action: openBoard) {
                Text("Task board").font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Ink.onHero).accessibilityLabel("Open task board")
        }
    }

    private func glanceStrip(day: Date, dueCount: Int) -> some View {
        let entries = journal.entries(on: day)
        let energy = LoggedEnergy(entries)
        let food = energy.calories.map { "\($0.whole) \(energy.isPartial ? "known kcal" : "kcal")" }
            ?? (entries.isEmpty ? "No entries" : "Calories unknown")
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button { openBoard() } label: {
                glanceTile(
                    icon: "checkmark.circle",
                    tint: Ink.forest,
                    label: "Tasks",
                    value: board.ready && board.issue == nil ? "\(dueCount) left" : "—"
                )
            }
            Button { tab = .food } label: {
                glanceTile(
                    icon: "flame",
                    tint: Ink.signal,
                    label: "Food",
                    value: food
                )
            }
            Button { tab = .shield } label: {
                glanceTile(
                    icon: "hourglass",
                    tint: Ink.citrus,
                    label: "Shield",
                    value: "Manage"
                )
            }
        }
        .buttonStyle(.plain)
    }

    private func glanceTile(icon: String, tint: Color, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(tint)
                Text(label).font(.caption).foregroundStyle(Ink.muted)
            }
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Ink.line.opacity(0.85), lineWidth: 0.75)
        }
    }

    private func taskList(_ due: [WorkspaceTask], day: Date) -> some View {
        let completedToday = board.tasks.filter {
            $0.completed && $0.completedAt.map { Calendar.current.isDate($0, inSameDayAs: day) } == true
        }.count
        let totalToday = due.count + completedToday
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Task list").font(.system(.title2, design: .serif).weight(.medium)).accessibilityAddTraits(.isHeader)
                if board.ready && board.issue == nil {
                    Text("\(due.count)").font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Ink.muted).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Ink.raised, in: Capsule()).accessibilityIdentifier("today-task-count")
                }
                Spacer()
                Button { adding = true } label: {
                    Label("Add", systemImage: "plus").font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Add today’s task")
            }
            if board.ready && board.issue == nil && totalToday > 0 {
                HStack(spacing: 8) {
                    ProgressView(value: Double(completedToday), total: Double(max(1, totalToday)))
                        .tint(Ink.forest)
                    Text("\(completedToday)/\(totalToday) done")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Ink.muted)
                }
                .padding(.bottom, 4)
            }
            if let error = board.issue {
                Text(error).font(.subheadline).foregroundStyle(Ink.muted)
            }
            ForEach(due.prefix(3)) { task in
                Divider()
                MobileTaskRow(task: task)
            }
            if due.isEmpty, board.ready, board.issue == nil {
                Text("Nothing left on today’s list").font(.subheadline).foregroundStyle(Ink.muted)
            } else if !board.ready && board.busy {
                ProgressView("Loading tasks").font(.subheadline)
            }
            Divider()
            Button(action: openBoard) {
                Label("Open task board", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        }.panel()
    }

    private func foodJournal(day: Date) -> some View {
        let entries = journal.entries(on: day)
        let known = entries.filter { !$0.unknownEnergy }
        let calories = known.reduce(0) { $0 + $1.energy }
        let goal = journal.data.goal(on: day)
        let macroGoals = journal.data.macroGoals
        return VStack(alignment: .leading, spacing: 12) {
            Button { tab = .food } label: {
                HStack {
                    Text("Food journal").font(.system(.title2, design: .serif).weight(.medium))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.signal)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Open food journal")

            if let latest = entries.last {
                HStack(spacing: 14) {
                    if let goal, !known.isEmpty {
                        RingGauge(progress: calories / Double(max(1, goal)), tint: Ink.signal, lineWidth: 5) {
                            Image(systemName: "flame.fill").font(.caption).foregroundStyle(Ink.signal)
                        }.frame(width: 44, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if known.isEmpty {
                            Text("Calories unknown").font(.subheadline).foregroundStyle(Ink.muted)
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(calories.whole)
                                    .font(.system(.title, design: .serif).weight(.medium)).monospacedDigit()
                                Text(known.count == entries.count ? "kcal" : "known kcal")
                                    .font(.subheadline).foregroundStyle(Ink.muted)
                            }
                        }
                        if let goal {
                            let remaining = Double(goal) - calories
                            Text(known.count != entries.count ? "Daily goal · \(goal.formatted()) kcal" :
                                (remaining >= 0 ? "\(remaining.whole) kcal left of \(goal.formatted())" :
                                    "\((-remaining).whole) kcal above \(goal.formatted()) goal"))
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                    }
                }
                MacroStrip(entries: entries, goals: macroGoals)
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Latest · \(latest.meal.rawValue)").font(.caption).foregroundStyle(Ink.muted)
                    Text(latest.food.name).font(.headline)
                    Text(latest.portionLabel + (latest.unknownEnergy ? " · Calories unknown" : " · \(latest.energy.whole) kcal"))
                        .font(.caption).foregroundStyle(Ink.muted)
                }
            } else {
                Text(goal.map { "No foods logged · \($0.formatted()) kcal goal" } ?? "No foods logged today")
                    .font(.subheadline).foregroundStyle(Ink.muted)
            }
            FoodCaptureButtons(date: Calendar.current.startOfDay(for: day))
        }.panel()
    }
}

private struct DayClock: View {
    let date: Date

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width / 2, y: size.height / 2)
            for tick in 0..<60 {
                var mark = Path()
                let hour = tick.isMultiple(of: 5)
                mark.move(to: CGPoint(x: 0, y: -radius + 1))
                mark.addLine(to: CGPoint(x: 0, y: -radius + (hour ? 6 : 3)))
                context.stroke(mark, with: .color(Ink.onHero.opacity(hour ? 0.55 : 0.2)), lineWidth: hour ? 1.1 : 0.65)
                context.rotate(by: .degrees(6))
            }
            let time = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minutes = Double(time.minute ?? 0)
            func hand(_ angle: Double, length: CGFloat, width: CGFloat, color: Color) {
                var drawing = context
                drawing.rotate(by: .degrees(angle))
                var path = Path()
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: 0, y: -length))
                drawing.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand(Double((time.hour ?? 0) % 12) * 30 + minutes / 2, length: radius * 0.49, width: 2.5, color: Ink.onHero)
            hand(minutes * 6, length: radius * 0.76, width: 1.6, color: Ink.heroAccent)
            context.fill(Path(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4)), with: .color(Ink.heroAccent))
        }
        .frame(width: 60, height: 60)
        .accessibilityHidden(true)
    }
}

struct ProgressHub: View {
    @State private var program = false
    var body: some View {
        VStack(spacing: 0) {
            PillSegmentedBar(title: "Progress view", options: [("Weight", false), ("Program", true)], selection: $program)
                .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: 620)
            if program { ProgramView() } else { WeightView() }
        }.background(Ink.paper)
    }
}
