import SwiftUI

extension ActivitySession {
  var sport: Sport? {
    ["Swim": Sport.swim, "Cycling": .bike, "Run": .run, "Strength training": .strength][name]
  }
}
extension Journal {
  var sessions: [PlanBlock] { (data.blocks ?? []).sorted { $0.start < $1.start } }
  func candidates(_ session: PlanBlock, workouts: [ActivitySession]) -> [ActivitySession] {
    let used = Set(sessions.compactMap(\.workoutID))
    return workouts.filter {
      $0.sport == session.sport && Calendar.current.isDate($0.date, inSameDayAs: session.start)
        && !used.contains($0.id)
    }
  }
  func autoMatch(_ workouts: [ActivitySession]) {
    var blocks = data.blocks ?? []
    var changed = false
    for i in blocks.indices where blocks[i].workoutID == nil && blocks[i].sport != .focus {
      let b = blocks[i]
      let matches = candidates(b, workouts: workouts)
      guard matches.count == 1, abs(matches[0].date.timeIntervalSince(b.start)) <= 3 * 3600,
        blocks.filter({
          $0.workoutID == nil && $0.sport == b.sport
            && Calendar.current.isDate($0.start, inSameDayAs: b.start)
        }).count == 1
      else { continue }
      blocks[i].workoutID = matches[0].id
      blocks[i].completed = true
      changed = true
    }
    if changed { change { $0.blocks = blocks } }
  }
  func editBlock(_ id: UUID, _ edit: (inout PlanBlock) -> Void) {
    guard let index = data.blocks?.firstIndex(where: { $0.id == id }) else { return }
    change { data in edit(&data.blocks![index]) }
  }
}
struct FitnessHub: View {
  @EnvironmentObject private var journal: Journal
  @EnvironmentObject private var health: ActivityStore
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var setup = false
  @State private var progress = false
  @State private var chosen: PlanBlock?
  @Binding var selected: String

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        PageTitle(brand: Date.now.formatted(.dateTime.month(.wide).year()), title: "Fitness")
        if typeSize.isAccessibilitySize {
          sectionPicker.pickerStyle(.menu)
        } else {
          sectionPicker.pickerStyle(.segmented)
        }

        switch selected {
        case "Training":
          training
        case "Health":
          if !health.requested { HealthSharingAccess() }
          ScoreStrip(offersConnection: false)
          TrendsView()
          FitnessAgeCard()
          if health.requested { HealthSharingAccess() }
        default:
          progressButton
          workoutHistory
        }
      }.pageStyle()
    }.background(Ink.paper).refreshable { await health.refresh() }
      .sheet(isPresented: $setup) { RaceSetupView() }
      .sheet(isPresented: $progress) {
        NavigationStack { ProgressHub().toolbar { Button("Done") { progress = false } } }
      }
      .sheet(item: $chosen) { BlockDetail(block: $0) }
  }

  private var sectionPicker: some View {
    Picker("Fitness section", selection: $selected) {
      ForEach(["Training", "Health", "History"], id: \.self) { Text($0) }
    }
  }

  @ViewBuilder private var training: some View {
    trainingPlan

    if let next = journal.sessions.first(where: {
      !$0.completed && $0.sport != .focus && $0.end >= .now
    }) {
      VStack(alignment: .leading, spacing: 8) {
        Text("Next workout").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
        Button { chosen = next } label: { BlockRow(block: next) }.buttonStyle(.plain)
      }
    }

    if let week = Calendar.current.dateInterval(of: .weekOfYear, for: .now) {
      TrainingWeek(
        sessions: journal.sessions.filter { $0.sport != .focus && $0.start >= week.start && $0.start < week.end },
        workouts: health.workouts.filter { $0.date >= week.start && $0.date < week.end }
      )
    }

    let intensity = health.trainingIntensity()
    if intensity.measured > 0 {
      VStack(alignment: .leading, spacing: 7) {
        Kicker("Measured intensity · last four weeks").foregroundStyle(Ink.muted)
        Text("\(intensity.measured - intensity.elevated) easy / moderate min · \(intensity.elevated) vigorous min")
          .font(.headline)
        Text("Vigorous starts at 80% of your reference maximum heart rate. Includes measured minutes from swim, bike, and run workouts.")
          .font(.caption).foregroundStyle(Ink.muted)
      }.panel()
    }
    progressButton
  }

  private var trainingPlan: some View {
    let race = journal.data.race
    let action = race == nil ? "Create training plan" : "Review and adapt next week"
    return VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Kicker("Training plan")
        Spacer()
        Image(systemName: "flag.checkered").accessibilityHidden(true)
      }.foregroundStyle(Ink.heroAccent)
      Text(race?.goalTitle ?? "Plan your training")
        .font(.system(.largeTitle, design: .serif).weight(.medium)).fixedSize(horizontal: false, vertical: true)
      if let race {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: race.raceDate)).day ?? 0
        let date = race.raceDate.formatted(.dateTime.month(.abbreviated).day().year())
        Text(days > 0 ? "\(days) days to go · \(date)" : days == 0 ? "Plan ends today" : "Plan ended \(date)")
          .font(.subheadline)
      } else {
        Text("Set your goal and training days to build a weekly schedule.").font(.subheadline)
      }
      Button { setup = true } label: {
        HStack {
          Text(action).font(.subheadline.weight(.semibold))
          Spacer()
          Image(systemName: "arrow.right")
        }.padding(.horizontal, 14).frame(minHeight: 46)
          .foregroundStyle(Ink.hero).background(Ink.heroAccent, in: RoundedRectangle(cornerRadius: 10))
      }.buttonStyle(.plain).accessibilityLabel(action)
    }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
      .foregroundStyle(Ink.onHero).background(Ink.hero, in: RoundedRectangle(cornerRadius: 18))
  }

  private var progressButton: some View {
    Button { progress = true } label: {
      HStack(spacing: 12) {
        Image(systemName: "scalemass").foregroundStyle(Ink.signal)
        Text("Weight & weekly program").font(.headline)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Ink.muted)
      }.panel()
    }.buttonStyle(.plain)
  }

  @ViewBuilder private var workoutHistory: some View {
    Text("Recorded workouts").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
    if health.workouts.isEmpty {
      VStack(alignment: .leading, spacing: 9) {
        if health.loading && health.updated == nil {
          ProgressView("Loading workouts")
        } else {
          Text("No recorded workouts yet").font(.headline)
          Text(health.message ?? "Workouts shared from Apple Health will appear here.")
            .font(.subheadline).foregroundStyle(Ink.muted)
          Button(health.requested ? "Manage Health access" : "Connect Apple Health") {
            Task { await health.connect(.training) }
          }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
      }.panel()
    } else {
      let months = Dictionary(grouping: health.workouts) { workout in
        Calendar.current.dateInterval(of: .month, for: workout.date)?.start ?? workout.date
      }
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(months.keys.sorted(by: >), id: \.self) { month in
          Kicker(month.formatted(.dateTime.month(.wide).year())).foregroundStyle(Ink.muted)
            .padding(.vertical, 12).accessibilityAddTraits(.isHeader)
          ForEach(months[month] ?? []) { workout in
            HStack(spacing: 12) {
              Image(systemName: workout.sport?.symbol ?? "figure.walk")
                .foregroundStyle(Ink.signal).frame(width: 26).accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 3) {
                Text(workout.name).font(.headline)
                Text(workout.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Ink.muted)
              }
              Spacer(minLength: 4)
              VStack(alignment: .trailing, spacing: 3) {
                Text("\(workout.minutes.whole) min").font(.subheadline.weight(.semibold)).monospacedDigit()
                if let km = workout.km { Text("\(km.amount) km").font(.caption).foregroundStyle(Ink.muted) }
              }
            }.padding(.vertical, 12).accessibilityElement(children: .combine)
            Divider()
          }
        }
      }
    }
  }
}

private struct TrainingWeek: View {
  let sessions: [PlanBlock]
  let workouts: [ActivitySession]

  var body: some View {
    let sports = [Sport.swim, .bike, .run, .strength].filter { sport in
      sessions.contains { $0.sport == sport } || workouts.contains { $0.sport == sport }
    }
    VStack(alignment: .leading, spacing: 10) {
      Text("This week").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
      if sports.isEmpty {
        Text("No swim, ride, run, or strength sessions logged or planned this week.")
          .font(.subheadline).foregroundStyle(Ink.muted).panel()
      } else {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(sports) { sport in
            if sport != sports.first { Divider() }
            let planned = sessions.filter { $0.sport == sport }
            let recorded = workouts.filter { $0.sport == sport }
            let manual = planned.filter { $0.completed && $0.workoutID == nil }.reduce(0) { $0 + ($1.actualMinutes ?? $1.minutes) }
            let actual = manual + Int(recorded.reduce(0) { $0 + $1.minutes }.rounded())
            let goal = planned.reduce(0) { $0 + $1.minutes }
            let distances = recorded.compactMap(\.km)
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .firstTextBaseline) {
                Label(sport.rawValue, systemImage: sport.symbol).font(.headline)
                Spacer(minLength: 6)
                Text(goal > 0 ? "\(actual) of \(goal) min" : "\(actual) min recorded")
                  .font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing)
              }
              if goal > 0 {
                ProgressView(value: min(Double(actual) / Double(goal), 1)).tint(Ink.signal)
                  .accessibilityHidden(true)
              }
              if !distances.isEmpty {
                Text("\(distances.reduce(0, +).amount) km recorded").font(.caption).foregroundStyle(Ink.muted)
              }
            }.accessibilityElement(children: .combine)
          }
        }.panel()
      }
    }
  }
}

struct RaceSetupView: View {
  @EnvironmentObject var journal: Journal
  @Environment(\.dismiss) var dismiss
  @EnvironmentObject var health: ActivityStore
  @State private var history = ""
  @State private var profile = RaceProfile()
  @State private var preview: [PlanBlock]?
  var body: some View {
    NavigationStack {
      Form {
        if let preview {
          Section("Review your training plan") {
            Text(
              "\(preview.count) sessions through \(profile.raceDate.formatted(date:.abbreviated,time:.omitted))"
            )
            Text(
              "Aim for roughly four easy sessions per quality session over four weeks. Easy work builds aerobic endurance and leaves room to recover between intervals. Recovery weeks and tapering can shift the mix."
            ).font(.callout)
            let fourWeeks = preview.filter {
              $0.start < Calendar.current.date(byAdding: .day, value: 28, to: .now)!
            }
            let easy = fourWeeks.filter { ($0.qualityMinutes ?? 0) == 0 }.count
            Text(
              "Next four weeks · \(easy) of \(fourWeeks.count) sessions easy · \(fourWeeks.reduce(0){$0+($1.qualityMinutes ?? 0)}) interval minutes planned"
            )
            ForEach(preview.prefix(14)) { b in
              VStack(alignment: .leading) {
                BlockRow(block: b)
                Text(b.detail).font(.caption)
              }
            }
            Button("Adjust plan") { self.preview = nil }
          }
        } else {
          Section("Goal") {
            Picker(
              "Sport",
              selection: Binding(get: { profile.discipline }, set: { profile.focusSport = $0 })
            ) {
              ForEach(["Triathlon", "Run", "Ride", "Swim"], id: \.self) { Text($0) }
            }
            Toggle(
              "General fitness",
              isOn: Binding(get: { profile.openGoal == true }, set: { profile.openGoal = $0 }))
            if profile.discipline == "Triathlon" && profile.openGoal != true {
              Picker("Distance", selection: $profile.distance) {
                Text("70.3").tag("70.3")
                Text("140.6").tag("140.6")
              }
            }
            DatePicker(
              "Plan through", selection: $profile.raceDate,
              in: Date.now...Calendar.current.date(byAdding: .year, value: 3, to: .now)!,
              displayedComponents: .date)
          }
          Section("Current weekly training") {
            Text(history).font(.caption)
            Stepper("Swim · \(profile.swim) min", value: $profile.swim, in: 0...600, step: 5)
            Stepper("Ride · \(profile.bike) min", value: $profile.bike, in: 0...1500, step: 5)
            Stepper("Run · \(profile.run) min", value: $profile.run, in: 0...900, step: 5)
            Toggle("Learning to swim", isOn: $profile.learning)
            Toggle("Regular pool access", isOn: $profile.pool)
          }
          Section("Weekly availability") {
            Stepper("\(profile.hours) hours available", value: $profile.hours, in: 2...25)
            HStack {
              ForEach(1...7, id: \.self) { day in
                Button {
                  if !profile.days.insert(day).inserted { profile.days.remove(day) }
                } label: {
                  Text(Calendar.current.veryShortWeekdaySymbols[day - 1]).frame(
                    maxWidth: .infinity, minHeight: 35
                  ).background(profile.days.contains(day) ? Ink.sage : Ink.surface, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
              }
            }
            Picker("Long-session day", selection: $profile.longDay) {
              ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
            }
            Stepper("Start time · \(profile.startHour):00", value: $profile.startHour, in: 5...20)
          }
          if let issue = profile.issue() { Text(issue).foregroundStyle(.secondary) }
          Button("Preview training plan") {
            let fixed = journal.sessions.filter(\.keepWhenReplanning)
            preview = profile.sessions().filter { $0.fits(around: fixed) }
          }.disabled(
            profile.issue() != nil)
        }
      }.onAppear {
        profile = journal.data.race ?? RaceProfile()
        if profile.raceDate < .now { profile.raceDate = RaceProfile().raceDate }
        history = profile.useHistory(
          workouts: health.workouts, blocks: journal.sessions,
          referenceMax: UserDefaults.standard.object(forKey: "training.maxHR") as? Int ?? 185)
        let readiness = health.reading(.recovery, day: .now, blocks: journal.sessions)
        profile.recoveryWeek = !readiness.provisional && (readiness.value ?? 100) < 45
        if profile.recoveryWeek == true {
          history +=
            "\nYour recovery is below your usual range. This preview starts with an easier week."
        }
      }.navigationTitle("Training plan").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        if let preview {
          ToolbarItem(placement: .confirmationAction) {
            Button("Save training plan") {
              if journal.change({
                $0.race = profile
                let retained = ($0.blocks ?? []).filter(\.keepWhenReplanning)
                $0.blocks =
                  retained + preview.filter { $0.start > .now && $0.fits(around: retained) }
              }) {
                dismiss()
              }
            }
          }
        }
      }
    }
  }
}
struct BlockRow: View {
  var block: PlanBlock
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: block.sport.symbol).frame(width: 42, height: 42).background(
        Ink.sage, in: RoundedRectangle(cornerRadius: 12))
      VStack(alignment: .leading, spacing: 4) {
        Text(block.title).font(.headline)
        Text(block.start.formatted(date: .abbreviated, time: .shortened)).font(.caption)
          .foregroundStyle(Ink.muted)
      }
      Spacer()
      Text("\(block.minutes)m").monospacedDigit()
      if block.completed { Image(systemName: "checkmark.circle.fill") }
    }.panel()
  }
}
struct BlockDetail: View {
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var board: PhoneTasks
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var agenda: AgendaService
  @Environment(\.dismiss) var dismiss
  let block: PlanBlock
  @State var date: Date
  @State var minutes: Int
  @State private var publish: Bool
  @State private var message: String?
  init(block: PlanBlock) {
    self.block = block
    _date = State(initialValue: block.start)
    _minutes = State(initialValue: block.minutes)
    _publish = State(initialValue: block.eventID != nil)
  }
  var body: some View {
    let current = journal.sessions.first { $0.id == block.id } ?? block
    NavigationStack {
      Form {
        Section {
          Label(current.title, systemImage: current.sport.symbol).font(.title2)
          Text(current.detail)
          Text(current.start.formatted())
          Text("\(current.minutes) min planned")
        }
        if !current.completed {
          Section(current.sport == .focus ? "Focus session" : "Workout") {
            if let started = current.startedAt {
              Text(started, style: .timer).monospacedDigit()
              Button("Finish session") {
                Task {
                  await finish(
                    current, actualMinutes: max(1, Int(Date.now.timeIntervalSince(started) / 60)))
                }
              }
            } else {
              Button("Start session") { journal.editBlock(block.id) { $0.startedAt = .now } }
            }
          }
          Section("Schedule") {
            DatePicker("Starts", selection: $date)
            Stepper("\(minutes) minutes", value: $minutes, in: 1...720)
            if agenda.connected {
              Toggle("Apple Calendar", isOn: $publish).disabled(current.eventID != nil)
            } else {
              Button("Connect Apple Calendar") {
                Task {
                  do {
                    try await agenda.connect()
                    publish = true
                  } catch { message = error.localizedDescription }
                }
              }
            }
            Button("Save schedule") {
              var draft = block
              draft.start = date
              draft.minutes = minutes
              do {
                try agenda.save(draft, previous: block, journal: journal, publish: publish)
                dismiss()
              } catch { message = error.localizedDescription }
            }
          }
          Section("Completion") {
            ForEach(journal.candidates(current, workouts: health.workouts)) { w in
              Button(
                "Match \(w.name) · \(w.minutes.whole) min · \(w.date.formatted(date:.omitted,time:.shortened))"
              ) {
                guard
                  journal.candidates(current, workouts: health.workouts).contains(where: {
                    $0.id == w.id
                  })
                else { return }
                journal.editBlock(block.id) {
                  $0.workoutID = w.id
                  $0.completed = true
                }
              }
            }
            Button("Mark completed") { Task { await finish(current, actualMinutes: nil) } }
          }
        } else {
          Section("Completed") {
            if let duration = current.actualMinutes { Text("Recorded duration · \(duration) min") }
            if let w = health.workouts.first(where: { $0.id == current.workoutID }) {
              Text(
                "Apple Health · \(w.minutes.whole) min" + (w.km.map { " · \($0.amount) km" } ?? ""))
            }
            if current.sport != .focus {
              Picker(
                "Perceived effort",
                selection: Binding(
                  get: { current.effort ?? 0 },
                  set: { n in journal.editBlock(block.id) { $0.effort = n == 0 ? nil : n } })
              ) {
                Text("Unrated").tag(0)
                ForEach(1...10, id: \.self) { Text("\($0)/10").tag($0) }
              }
            }
          }
        }
        if let message { Text(message) }
      }.navigationTitle("Session").navigationBarTitleDisplayMode(.inline).toolbar {
        Button("Done") { dismiss() }
      }
    }
  }
  private func finish(_ session: PlanBlock, actualMinutes: Int?) async {
    if let key = session.taskKey,
      let task = board.tasks.first(where: { $0.id.lastPathComponent == key }), !task.completed
    {
      await board.update(task, .complete(true))
      guard board.tasks.first(where: { $0.id == task.id })?.completed == true else {
        message = board.issue ?? "The task could not be completed."
        return
      }
    }
    journal.editBlock(session.id) {
      $0.actualMinutes = actualMinutes
      $0.completed = true
    }
  }

}
