import SwiftUI
import UserNotifications

extension Journal {
  func minutes(for task: WorkspaceTask) -> Int {
    max(1, min(1440, task.estimatedMinutes ?? 25))
  }
  func orderValue(_ task: WorkspaceTask) -> Double {
    TaskOrder.value(rank: task.boardRank, created: task.created,
                    legacyIndex: data.taskOrder?.firstIndex(of: task.id.lastPathComponent))
  }
  func ordered(_ tasks: [WorkspaceTask]) -> [WorkspaceTask] {
    tasks.sorted { (orderValue($0), $0.id.lastPathComponent) < (orderValue($1), $1.id.lastPathComponent) }
  }
}
struct FocusPanel: View {
  @EnvironmentObject private var board: PhoneTasks
  @EnvironmentObject private var journal: Journal
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let tasks = journal.ordered(board.today(on: .now))
    if let clock = journal.data.focusTimer {
      let total = max(1, clock.duration)
      TimelineView(.periodic(from: .now, by: 1)) { tick in
        let remaining = Int(ceil(clock.seconds(tick.date)))
        focusCard(remaining == 0 ? "Focus complete" : clock.started == nil ? "Focus paused" : "In focus", title: clock.title, remainingCount: tasks.filter { $0.id.lastPathComponent != clock.key }.count) {
          HStack(spacing: 16) {
            RingGauge(progress: Double(remaining) / total, tint: Ink.heroAccent, track: Color.white.opacity(0.14), lineWidth: 6) {
              Image(systemName: clock.started == nil ? "pause.fill" : "flame.fill")
                .font(.subheadline)
                .foregroundStyle(Ink.heroAccent)
            }
            .frame(width: 54, height: 54)
            Text(Duration.seconds(remaining).formatted(.time(pattern: remaining >= 3600 ? .hourMinuteSecond : .minuteSecond(padMinuteToLength: 2))))
              .font(.system(.largeTitle, design: .monospaced).weight(.medium))
              .foregroundStyle(Ink.heroAccent).monospacedDigit()
              .accessibilityLabel(Duration.seconds(remaining).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)) + " remaining")
          }
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) { timerControls(clock, remaining: remaining, tasks: tasks) }.fixedSize()
            VStack(alignment: .leading, spacing: 4) { timerControls(clock, remaining: remaining, tasks: tasks) }
          }
        }
      }
    } else if let task = tasks.first(where: { !$0.waiting }) {
      let key = task.id.lastPathComponent
      let minutes = journal.minutes(for: task)
      focusCard("Next focus", title: task.title, remainingCount: max(0, tasks.count - 1)) {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
          Button {
            journal.change {
              $0.startFocus(key: key, title: task.title, minutes: minutes)
            }
          } label: {
            Label("Start focus", systemImage: "play.fill")
          }.buttonStyle(FocusActionStyle())
          Text("\(ActivityStore.duration(Double(minutes))) timebox").font(.subheadline.monospacedDigit()).foregroundStyle(Ink.onHero.opacity(0.8))
        }
      }
    }
  }

  private func focusCard<Content: View>(_ status: String, title: String, remainingCount: Int = 0, @ViewBuilder content: () -> Content) -> some View {
    let recap = journal.focusMinutesToday()
    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 7) {
        Image(systemName: "timer").accessibilityHidden(true)
        Kicker(status)
        Spacer()
        if recap.sessions > 0 {
          StatusPill(text: "\(ActivityStore.duration(recap.minutes)) today", icon: "checkmark.circle.fill", tint: Ink.heroAccent, background: Color.white.opacity(0.12))
        }
        if remainingCount > 0 {
          StatusPill(text: "+\(remainingCount) queued", tint: Ink.heroAccent, background: Color.white.opacity(0.12))
        }
      }.font(.subheadline).foregroundStyle(Ink.heroAccent)
      Text(title).font(.system(.title, design: .serif).weight(.medium))
        .accessibilityAddTraits(.isHeader)
      content()
    }.heroSurface(cornerRadius: 20)
  }

  @ViewBuilder private func timerControls(_ clock: TaskClock, remaining: Int, tasks: [WorkspaceTask]) -> some View {
    if remaining > 0 {
      Button(clock.started == nil ? "Resume" : "Pause") {
        journal.change { data in
          data.focusTimer?.remaining = clock.seconds(.now)
          data.focusTimer?.started = clock.started == nil ? .now : nil
        }
      }.buttonStyle(FocusActionStyle())
    }
    if let task = tasks.first(where: { $0.id.lastPathComponent == clock.key }) {
      Button("Finish task") {
        Task {
          await board.update(task, .complete(true))
          if let updated = board.tasks.first(where: { $0.id == task.id }), updated.completed {
            journal.finishFocus(for: clock.key, at: updated.completedAt ?? .now)
          }
        }
      }.buttonStyle(FocusActionStyle()).disabled(!task.writable || board.busy)
    }
    Button("End timer") { journal.finishFocus(for: clock.key) }
      .buttonStyle(.plain).font(.subheadline.weight(.medium)).frame(minHeight: 44)
  }
}

private struct FocusActionStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.subheadline.weight(.semibold)).padding(.horizontal, 15)
      .frame(minHeight: 44).foregroundStyle(Ink.hero).background(Ink.heroAccent, in: Capsule())
      .opacity(!enabled || configuration.isPressed ? 0.6 : 1)
  }
}

struct PlanHub: View {
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var board: PhoneTasks
  @EnvironmentObject var health: ActivityStore
  @Environment(\.dynamicTypeSize) private var typeSize
  @Binding var section: String
  let openShield: () -> Void
  @State var day = Calendar.current.startOfDay(for: .now)
  @State private var alerts = false
  @State private var adding = false
  @State private var chosen: PlanBlock?
  private let cal = Calendar.current

  init(section: Binding<String>, day: Date = Calendar.current.startOfDay(for: .now), openShield: @escaping () -> Void) {
    _section = section
    self.openShield = openShield
    _day = State(initialValue: day)
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 12) {
        HStack {
          PageTitle(brand: Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), title: "Plan")
          Button { alerts = true } label: {
            Image(systemName: "bell").frame(width: 44, height: 44).background(Ink.raised, in: Circle())
          }.buttonStyle(.plain).accessibilityLabel("Reminders")
        }
        PillSegmentedBar(
          title: "Plan section", options: [("Calendar", "Calendar"), ("Focus queue", "Focus"), ("Tasks", "Tasks")],
          selection: $section
        )
      }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8).frame(maxWidth: 620)

      if section == "Tasks" {
        MobileTaskBoard(openShield: openShield)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            if section == "Focus" {
              focusQueue
            } else {
              month
              dayDetail
            }
          }.pageStyle()
        }.id(section)
      }
    }.background(Ink.paper).foregroundStyle(Ink.text)
      .sheet(isPresented: $alerts) { ReminderView() }
      .sheet(isPresented: $adding) { CaptureTaskSheet() }
      .sheet(item: $chosen) { BlockDetail(block: $0) }
  }

  @ViewBuilder private var focusQueue: some View {
    let tasks = journal.ordered(board.today(on: .now))
    FocusPanel()
    HStack {
      Text("Focus queue").font(.system(.title2, design: .serif).weight(.medium)).accessibilityAddTraits(.isHeader)
      Spacer()
      Button { adding = true } label: {
        Label("Add task", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
      }.accessibilityLabel("Add Today task").foregroundStyle(Ink.signal)
    }
    if let issue = board.issue { Text(issue).font(.footnote).foregroundStyle(Ink.muted) }
    if tasks.isEmpty {
      if board.ready && board.issue == nil {
        Text("Add a Today task to start a focus session.").font(.body).foregroundStyle(Ink.muted)
      } else if board.busy { ProgressView() }
    } else {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
          if index > 0 { Divider().padding(.vertical, 10) }
          MobileTaskRow(task: task)
          HStack(spacing: 12) {
            Stepper(value: Binding(
              get: { journal.minutes(for: task) },
              set: { minutes in Task { await board.update(task, .estimate(minutes)) } }),
              in: 5...max(180, journal.minutes(for: task)), step: 5) {
                Text(ActivityStore.duration(Double(journal.minutes(for: task)))).font(.subheadline.monospacedDigit())
              }.accessibilityLabel("Focus estimate for " + task.title).disabled(board.busy || !task.writable)
            if index > 0 && task.writable {
              Button {
                let prior = index > 1 ? journal.orderValue(tasks[index - 2]) : nil
                let rank = TaskOrder.before(journal.orderValue(tasks[index - 1]), after: prior)
                Task { await board.update(task, .rank(rank)) }
              } label: {
                Image(systemName: "arrow.up").frame(width: 44, height: 44)
              }.accessibilityLabel("Move up").disabled(board.busy)
            }
          }.foregroundStyle(Ink.muted)
        }
      }.panel()
    }
    let recap = journal.focusMinutesToday()
    let todayLog = (journal.data.focusLog ?? []).filter { cal.isDateInToday($0.completedAt) }
    if recap.sessions > 0 {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Focused today").font(.system(.title3, design: .serif).weight(.medium))
          Spacer()
          StatusPill(text: "\(recap.sessions) \(recap.sessions == 1 ? "session" : "sessions") · \(ActivityStore.duration(recap.minutes))", icon: "flame.fill", tint: Ink.signal)
        }
        ForEach(todayLog.prefix(5)) { item in
          Divider()
          HStack {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.forest)
            Text(item.title).font(.subheadline).lineLimit(1)
            Spacer()
            Text(ActivityStore.duration(item.minutes)).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
          }
        }
      }.panel()
    }
  }

  private var month: some View {
    let first = cal.dateInterval(of: .month, for: day)!.start
    let count = cal.range(of: .day, in: .month, for: day)!.count
    let leading = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
    let foodDays = Set(journal.data.entries.map { cal.startOfDay(for: $0.date) })
    let workoutDays = Set(health.workouts.map { cal.startOfDay(for: $0.date) })
    let plannedDays = Set(journal.sessions.map { cal.startOfDay(for: $0.start) })

    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(day.formatted(.dateTime.month(.wide).year()))
          .font(.system(.title2, design: .serif).weight(.medium)).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
        monthButton("Previous month", symbol: "chevron.left", step: -1)
        monthButton("Next month", symbol: "chevron.right", step: 1)
      }
      Divider()
      if typeSize.isAccessibilitySize {
        DatePicker("Agenda date", selection: $day, displayedComponents: .date)
          .datePickerStyle(.compact).frame(minHeight: 44)
      } else {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
          ForEach(0..<7, id: \.self) { index in
            Text(cal.veryShortWeekdaySymbols[(index + cal.firstWeekday - 1) % 7])
              .font(.system(.caption, design: .monospaced).weight(.semibold))
              .foregroundStyle(Ink.muted).padding(.vertical, 4).accessibilityHidden(true)
          }
          ForEach(0..<(leading + count), id: \.self) { index in
            if index < leading {
              Color.clear.frame(minHeight: 44).accessibilityHidden(true)
            } else {
              let date = cal.date(byAdding: .day, value: index - leading, to: first)!
              dayButton(date, food: foodDays.contains(date), workout: workoutDays.contains(date), planned: plannedDays.contains(date))
            }
          }
        }
        HStack(spacing: 16) {
          legend("Meals", color: Ink.citrus)
          legend("Workouts", color: Ink.sleep)
          legend("Planned", color: Ink.signal)
        }.padding(.top, 4)
      }
    }.panel()
  }

  private func monthButton(_ title: String, symbol: String, step: Int) -> some View {
    Button { day = cal.date(byAdding: .month, value: step, to: day) ?? day } label: {
      Image(systemName: symbol).font(.subheadline.weight(.medium)).frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(title)
  }

  private func legend(_ title: String, color: Color) -> some View {
    HStack(spacing: 4) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(title).font(.caption2).foregroundStyle(Ink.muted)
    }
  }

  private func dayButton(_ date: Date, food: Bool, workout: Bool, planned: Bool) -> some View {
    let selected = cal.isDate(date, inSameDayAs: day)
    let today = cal.isDateInToday(date)
    let marks = [(food, "Meals"), (workout, "Workouts"), (planned, "Planned")].compactMap { $0.0 ? $0.1 : nil }
    return Button { day = date } label: {
      VStack(spacing: 2) {
        Text(date.formatted(.dateTime.day())).font(.subheadline.weight(selected || today ? .bold : .regular))
          .foregroundStyle(today || selected ? Ink.signal : Ink.text)
        HStack(spacing: 2) {
          if food { Circle().fill(Ink.citrus).frame(width: 4, height: 4) }
          if workout { Circle().fill(Ink.sleep).frame(width: 4, height: 4) }
          if planned { Circle().fill(Ink.signal).frame(width: 4, height: 4) }
        }.frame(height: 4)
      }.frame(maxWidth: .infinity, minHeight: 44)
        .background {
          if selected {
            Circle().fill(Ink.signal.opacity(0.08))
              .overlay { Circle().strokeBorder(Ink.signal, lineWidth: 1.3) }
              .frame(width: 38, height: 38)
          }
        }
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel((today ? "Today, " : "") + date.formatted(date: .complete, time: .omitted))
      .accessibilityValue(marks.joined(separator: ", "))
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private var dayDetail: some View {
    let blocks = journal.sessions.filter { cal.isDate($0.start, inSameDayAs: day) }
    let matched = Set(blocks.compactMap(\.workoutID))
    let workouts = health.workouts.filter { cal.isDate($0.date, inSameDayAs: day) && !matched.contains($0.id) }
    let entries = journal.entries(on: day)
    let tasks = board.tasks.filter { task in
      task.onAgenda(day) || task.completedAt.map { cal.isDate($0, inSameDayAs: day) } == true
    }
    VStack(alignment: .leading, spacing: 4) {
      Kicker("Daily agenda").foregroundStyle(Ink.signal)
      Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
        .font(.system(.title2, design: .serif).weight(.medium)).accessibilityAddTraits(.isHeader)
    }
    if !blocks.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Kicker("Scheduled").foregroundStyle(Ink.muted)
        ForEach(blocks) { block in
          Button { chosen = block } label: { BlockRow(block: block) }.buttonStyle(.plain)
        }
      }
    }
    if !workouts.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        Kicker("Recorded workouts").foregroundStyle(Ink.muted)
        ForEach(workouts) { workout in
          Label("\(workout.name) · \(ActivityStore.duration(workout.minutes))", systemImage: workout.sport?.symbol ?? "figure.walk")
            .font(.subheadline)
        }
      }.panel()
    }
    if !entries.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        Kicker("Meal journal").foregroundStyle(Ink.muted)
        ForEach(Meal.allCases, id: \.self) { meal in
          let foods = entries.filter { $0.meal == meal }
          if !foods.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
              Label(meal.rawValue, systemImage: meal.icon).font(.subheadline.weight(.semibold))
              Text(foods.map { $0.food.name }.joined(separator: ", ")).font(.subheadline)
              let energy = LoggedEnergy(foods)
              if let calories = energy.calories {
                Text("\(calories.whole) \(energy.isPartial ? "known calories" : "calories")")
                  .font(.caption).foregroundStyle(Ink.muted)
              } else {
                Text("Calories unknown").font(.caption).foregroundStyle(Ink.muted)
              }
            }
          }
        }
      }.panel()
    }
    if !tasks.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        Kicker("Tasks").foregroundStyle(Ink.muted).padding(.bottom, 6)
        ForEach(tasks) { task in
          MobileTaskRow(task: task)
          if tasks.last?.id != task.id { Divider() }
        }
      }.panel()
    }
    if blocks.isEmpty && workouts.isEmpty && entries.isEmpty && tasks.isEmpty {
      if board.busy && !board.ready { ProgressView() }
      else if board.issue == nil {
        Label("Nothing logged or scheduled for this day.", systemImage: "calendar")
          .font(.subheadline).foregroundStyle(Ink.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
      }
    }
    if let issue = board.issue { Text(issue).font(.footnote).foregroundStyle(Ink.muted) }
  }
}

struct ReminderView: View {
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var agenda: AgendaService
  @Environment(\.dismiss) var dismiss
  @State private var value = ReminderSettings()
  @State private var error: String?
  @State private var saving = false
  var body: some View {
    NavigationStack {
      Form {
        Toggle("Enable reminders", isOn: $value.enabled)
        Section("Reminder types") {
          category("Morning agenda", \.morning); category("Meals", \.meals); category("Due tasks", \.tasks)
          category("Training", \.training); category("Pantry expiry", \.pantry)
        }
        Section("Daily agenda and meal prompts") {
          hour("Morning agenda", $value.digest)
          hour("Breakfast", $value.breakfast)
          hour("Lunch", $value.lunch)
          hour("Dinner", $value.dinner)
        }
        Section("Tasks and training") {
          Text("Due tasks use their scheduled time. All-day tasks are due at 9 am.")
          Stepper(
            value.lead == 0 ? "Alert at session start" : "Alert \(ActivityStore.duration(Double(value.lead))) before session", value: $value.lead, in: 0...120, step: 5)
        }
        Section("Quiet hours") {
          hour("From", $value.quietStart)
          hour("Until", $value.quietEnd)
        }
        if let error { Text(error) }
      }.navigationTitle("Reminders").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            Task {
              saving = true
              defer { saving = false }
              do {
                if value.enabled {
                  guard
                    try await UNUserNotificationCenter.current().requestAuthorization(options: [
                      .alert, .sound,
                    ])
                  else {
                    error = "Enable notifications for LifeOS in Settings."
                    return
                  }
                }
                if journal.change({ $0.reminders = value }) { dismiss() }
              } catch { self.error = error.localizedDescription }
            }
          }.disabled(saving)
        }
      }
    }.onAppear { value = journal.data.reminders ?? ReminderSettings() }
  }
  private func category(_ name:String,_ field:WritableKeyPath<ReminderSettings,Bool?>) -> some View {
    Toggle(name,isOn:Binding(get:{value[keyPath:field] != false},set:{value[keyPath:field]=$0}))
  }
  private func hour(_ name: String, _ binding: Binding<Int>) -> some View {
    Picker(name, selection: binding) {
      ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
    }
  }
}
