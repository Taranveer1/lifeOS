import SwiftUI

extension ActivitySession {
  var sport: Sport? {
    ["Swim": Sport.swim, "Cycling": .bike, "Run": .run, "Strength training": .strength][name]
  }
  var averagePaceOrSpeed: String {
    guard let km, km.isFinite, km > 0, minutes.isFinite, minutes > 0 else { return "—" }
    if sport == .bike { return "\((km * 60 / minutes).amount) km/h" }
    let isSwim = sport == .swim
    let seconds = (minutes * 60 / km * (isSwim ? 0.1 : 1)).rounded()
    guard seconds < Double(Int.max) else { return "—" }
    let pace = Int(seconds)
    return String(format: "%d:%02d", pace / 60, pace % 60) + (isSwim ? " /100 m" : " /km")
  }
  static func distance(_ km: Double, sport: Sport?) -> String {
    if sport == .swim || (km > 0 && km < 1) { return "\((km * 1000).whole) m" }
    return "\(km.amount) km"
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
/// A matched journal entry and its Health workout represent a single activity.
struct WorkoutEntry: Identifiable {
  let block: PlanBlock?
  let workout: ActivitySession?
  let id: UUID
  let sport: Sport?
  let start: Date
  let minutes: Double
  let title: String
  var completed: Bool { workout != nil || block?.completed == true }

  private init(block: PlanBlock, workout: ActivitySession?) {
    self.block = block
    self.workout = workout
    id = block.id
    sport = block.sport
    start = workout?.date ?? block.start
    minutes = workout?.minutes ?? Double(block.actualMinutes ?? block.minutes)
    title = block.title
  }

  private init(workout: ActivitySession) {
    self.block = nil
    self.workout = workout
    id = workout.id
    sport = workout.sport
    start = workout.date
    minutes = workout.minutes
    title = workout.name
  }

  static func merge(_ blocks: [PlanBlock], _ workouts: [ActivitySession]) -> [Self] {
    var unmatched = Dictionary(workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var entries = blocks.filter { $0.sport != .focus }.map { block in
      Self(block: block, workout: block.workoutID.flatMap { unmatched.removeValue(forKey: $0) })
    }
    entries += unmatched.values.map { Self(workout: $0) }
    return entries.sorted { $0.start == $1.start ? $0.id.uuidString < $1.id.uuidString : $0.start > $1.start }
  }
}

private struct ActivityRow: View {
  let entry: WorkoutEntry
  var showDay: Bool
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let large = size >= .xxLarge
    let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 10))
    let when = entry.start.formatted(date: showDay ? .abbreviated : .omitted, time: .shortened)
    let source = entry.workout != nil ? "Apple Health" : entry.completed ? "LifeOS" : entry.block?.startedAt != nil ? "In progress" : "Planned"
    HStack(alignment: .center, spacing: 12) {
      if !size.isAccessibilitySize {
        Image(systemName: entry.sport?.symbol ?? "figure.walk").font(.headline)
          .foregroundStyle(entry.completed ? Ink.forest : Ink.citrus)
          .frame(width: 42, height: 42).background(entry.completed ? Ink.sage : Ink.citrus.opacity(0.1), in: Circle())
          .accessibilityHidden(true)
      }
      layout {
        VStack(alignment: .leading, spacing: 4) {
          Text(entry.title).font(.headline).fixedSize(horizontal: false, vertical: true)
          Text(when + " · " + source).font(.caption).foregroundStyle(Ink.muted)
          if let lifts = entry.block?.lifts, !lifts.isEmpty { LiftSummary(lifts: lifts) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: large ? .leading : .trailing, spacing: 3) {
          Text(ActivityStore.duration(entry.minutes)).font(.subheadline.weight(.semibold))
          if let km = entry.workout?.km, km > 0 {
            Text(ActivitySession.distance(km, sport: entry.sport)).font(.caption).foregroundStyle(Ink.muted)
          } else if let effort = entry.block?.effort {
            Text("Effort \(effort)/10").font(.caption).foregroundStyle(Ink.muted)
          }
        }.monospacedDigit().fixedSize(horizontal: !large, vertical: true)
      }
      Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Ink.muted)
    }.padding(.vertical, 11).contentShape(Rectangle())
  }
}

struct FitnessHub: View {
  @EnvironmentObject private var journal: Journal
  @EnvironmentObject private var health: ActivityStore
  @State private var setup = false
  @State private var offset = 0
  @State private var logging = false
  @State private var fuel = false
  @State private var progress = false
  @State private var chosen: PlanBlock?
  @State private var selectedWorkout: ActivitySession?
  @State private var historyFilter: Sport? = nil
  @Environment(\.dynamicTypeSize) private var size
  @Binding var selected: String

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 12) {
        HStack {
          Text("Fitness").font(.system(.largeTitle, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
          Spacer()
          Button { logging = true } label: {
            HStack(spacing: 6) {
              Image(systemName: "plus").fontWeight(.semibold)
              if !size.isAccessibilitySize { Text("Log workout") }
            }.font(.subheadline.weight(.semibold)).padding(.horizontal, 14)
              .frame(minWidth: 44, minHeight: 44).background(Ink.raised, in: Capsule())
          }.buttonStyle(.plain).accessibilityLabel("Log workout")
        }
        PillSegmentedBar(title: "Fitness section", options: ["Training", "Health", "Trends", "History"].map { ($0, $0) }, selection: $selected)
      }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8).frame(maxWidth: 620)

      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          switch selected {
          case "Training":
            TimelineView(.periodic(from: .now, by: 60)) { tick in
              VStack(alignment: .leading, spacing: 16) { training(now: tick.date) }
            }
          case "Health":
            if !health.requested { HealthSharingAccess() }
            PerformancePanel(day: .now, offersConnection: false)
            VitalsGridCard()
            if health.requested { HealthSharingAccess() }
          case "Trends":
            if !health.requested { HealthSharingAccess() }
            TrajectoryInsightsCard()
            TrendsView()
            FitnessAgeCard()
          default:
            workoutHistory
            progressButton
          }
        }.pageStyle()
      }.id(selected).refreshable { await health.refresh() }
    }.background(Ink.paper)
      .sheet(isPresented: $logging) { WorkoutLogSheet(dayOffset: selected == "Training" ? offset : 0) }
      .sheet(isPresented: $fuel) { NavigationStack { FuelPlanView() } }
      .sheet(isPresented: $setup) { RaceSetupView() }
      .sheet(isPresented: $progress) {
        NavigationStack { ProgressHub().toolbar { Button("Done") { progress = false } } }
      }
      .sheet(item: $chosen) { BlockDetail(block: $0) }
      .sheet(item: $selectedWorkout) { WorkoutDetailSheet(workout: $0) }
  }

  @ViewBuilder private func training(now: Date) -> some View {
    let cal = Calendar.current
    let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!
    let blocks = journal.sessions.filter { $0.sport != .focus }
    let sessions = blocks.filter { cal.isDate($0.start, inSameDayAs: day) }
    let start = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: now))!
    let marked = Set(blocks.filter { $0.start >= start }.map { cal.startOfDay(for: $0.start) })
      .union(health.workoutsByDay.keys.filter { $0 >= start })
    let workouts = health.workoutsByDay[day] ?? []
    let upcoming = blocks.first { !$0.completed && ($0.startedAt != nil || $0.end >= now) }

    TrainingDates(offset: $offset, now: now, activeDays: marked)
    PerformancePanel(day: day)

    if !sessions.isEmpty || !workouts.isEmpty {
      let entries = WorkoutEntry.merge(sessions, workouts)
      let ordered = entries.filter { !$0.completed }.reversed() + entries.filter(\.completed)
      activityList(ordered, title: offset == 0 ? "Today’s activities" : "Activities", showDay: false)
    } else if offset != 0 {
      Label("No workouts recorded this day", systemImage: "calendar")
        .font(.subheadline).foregroundStyle(Ink.muted).panel()
    }
    if offset == 0 {
      if let upcoming, !sessions.contains(where: { $0.id == upcoming.id }) {
        VStack(alignment: .leading, spacing: 8) {
          Text("Up next").font(.headline).accessibilityAddTraits(.isHeader)
          Button { chosen = upcoming } label: { BlockRow(block: upcoming) }.buttonStyle(.plain)
        }
      }
      trainingPlan
    }
    CardioLoadCard(day: day)
    TrainingFuelCard(day: day) { fuel = true }

    if offset == 0, let week = cal.dateInterval(of: .weekOfYear, for: now) {
      TrainingWeek(
        sessions: blocks.filter { week.contains($0.start) && $0.start < week.end },
        workouts: health.workouts.filter { $0.date >= week.start && $0.date < week.end }
      )
      progressButton
    }
  }

  private var trainingPlan: some View {
    let race = journal.data.race
    let action = race == nil ? "Create training plan" : "Review training plan"
    return HStack(spacing: 12) {
      Image(systemName: "flag.checkered").font(.title3).foregroundStyle(Ink.forest)
        .frame(width: 42, height: 42).background(Ink.sage, in: Circle())
      VStack(alignment: .leading, spacing: 4) {
        if let race {
          let cal = Calendar.current
          let days = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: race.raceDate)).day ?? 0
          Text(race.goalTitle).font(.headline)
          Text(days > 0 ? "\(days) days to go · \(race.raceDate.formatted(.dateTime.month(.abbreviated).day()))" : days == 0 ? "Plan ends today" : "Plan ended")
            .font(.caption).foregroundStyle(Ink.muted)
        }
        Button(action) { setup = true }.font(.subheadline.weight(.semibold)).foregroundStyle(Ink.signal)
          .frame(minHeight: 32)
        if race == nil {
          Text("Choose a race or build a weekly routine.").font(.caption).foregroundStyle(Ink.muted)
        }
      }
      Spacer(minLength: 0)
    }.panel(padding: 14)
  }

  private func activityList(_ entries: [WorkoutEntry], title: String, showDay: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(entries) { entry in
          if entry.id != entries.first?.id { Divider() }
          Button {
            if let block = entry.block { chosen = block }
            else { selectedWorkout = entry.workout }
          } label: {
            ActivityRow(entry: entry, showDay: showDay)
          }.buttonStyle(.plain)
        }
      }.padding(.horizontal, 14).padding(.vertical, 2).panel(padding: 0)
    }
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
    let history = WorkoutEntry.merge(journal.sessions.filter(\.completed), health.workouts)
    if !history.isEmpty {
      let cutoff = Calendar.current.date(byAdding: .day, value: -29, to: Calendar.current.startOfDay(for: .now))!
      let filtered = history.filter { historyFilter == nil || $0.sport == historyFilter }
      let recent = filtered.filter { $0.start >= cutoff && $0.start <= .now }
      let minutes = recent.reduce(0) { $0 + $1.minutes }
      let distance = recent.compactMap { $0.workout?.km }.reduce(0, +)
      let months = Dictionary(grouping: filtered) { entry in
        Calendar.current.dateInterval(of: .month, for: entry.start)?.start ?? entry.start
      }
      VStack(alignment: .leading, spacing: 12) {
        PillSegmentedBar(title: "Workout type",
          options: [("All", nil)] + [Sport.run, .bike, .swim, .strength].map { ($0.rawValue, Optional($0)) },
          selection: $historyFilter)
        VStack(alignment: .leading, spacing: 10) {
          Kicker("Last 30 days").foregroundStyle(Ink.muted)
          let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
          layout {
            summaryBox("Sessions", value: recent.count.formatted())
            summaryBox("Time", value: ActivityStore.duration(minutes))
            if historyFilter == .strength {
              let sets = recent.flatMap { $0.block?.lifts ?? [] }.reduce(0) { $0 + $1.sets }
              summaryBox("Sets", value: sets > 0 ? sets.formatted() : "—")
            } else {
              summaryBox("Distance", value: distance > 0 ? ActivitySession.distance(distance, sport: historyFilter) : "—")
            }
          }
        }.panel(padding: 12)
      }
      if filtered.isEmpty {
        Text("No workouts match this filter.").foregroundStyle(Ink.muted)
      }
      ForEach(months.keys.sorted(by: >), id: \.self) { month in
        let title = history.allSatisfy { $0.workout == nil } && months.count == 1
          ? "LifeOS workouts" : month.formatted(.dateTime.month(.wide).year())
        activityList(months[month] ?? [], title: title, showDay: true)
      }
    } else if health.loading && health.updated == nil {
      ProgressView("Loading workouts").panel()
    } else {
      VStack(alignment: .leading, spacing: 10) {
        Label("Workout history", systemImage: "figure.run").font(.headline)
        Text("Log a session here or share recorded workouts from Apple Health.")
          .font(.subheadline).foregroundStyle(Ink.muted)
        Button("Log your first workout") { logging = true }.buttonStyle(SolidButton())
      }.panel()
    }
    if health.workouts.isEmpty && !health.loading {
      Button(health.requested ? "Manage Health access" : "Connect Apple Health", systemImage: "heart.text.square") {
        Task { await health.connect(.training) }
      }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
    }
  }

  private func summaryBox(_ label: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(Ink.muted)
      Text(value).font(.headline.monospacedDigit())
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Ink.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }


}

private struct TrainingWeek: View {
  let sessions: [PlanBlock]
  let workouts: [ActivitySession]

  var body: some View {
    let sports = [Sport.swim, .bike, .run, .strength].filter { sport in
      sessions.contains { $0.sport == sport } || workouts.contains { $0.sport == sport }
    }
    let totalGoal = sessions.filter { $0.manuallyLogged != true }.reduce(0) { $0 + $1.minutes }
    let completed = WorkoutEntry.merge(sessions, workouts).filter(\.completed)
    let otherWorkouts = workouts.filter { $0.sport == nil }
    let totalDone = Int(completed.reduce(0) { $0 + $1.minutes }.rounded())
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Kicker("Weekly volume").foregroundStyle(Ink.muted)
          Text("This week").font(.system(.title2, design: .serif).weight(.medium)).accessibilityAddTraits(.isHeader)
        }
        Spacer()
        if totalGoal > 0 {
          RingGauge(progress: Double(totalDone) / Double(max(1, totalGoal)), tint: Ink.forest, lineWidth: 5) {
            Text("\(min(100, Int((Double(totalDone) / Double(max(1, totalGoal)) * 100).rounded())))%")
              .font(.system(size: 10, weight: .bold, design: .monospaced))
          }.frame(width: 44, height: 44)
        } else if totalDone > 0 {
          StatusPill(text: ActivityStore.duration(Double(totalDone)), icon: "flame.fill", tint: Ink.signal)
        }
      }
      if sports.isEmpty && otherWorkouts.isEmpty {
        Text("No workouts logged or planned this week.")
          .font(.subheadline).foregroundStyle(Ink.muted).panel()
      } else {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(sports) { sport in
            if sport != sports.first { Divider() }
            let planned = sessions.filter { $0.sport == sport }
            let recorded = workouts.filter { $0.sport == sport }
            let actual = Int(completed.filter { $0.sport == sport }.reduce(0) { $0 + $1.minutes }.rounded())
            let goal = planned.filter { $0.manuallyLogged != true }.reduce(0) { $0 + $1.minutes }
            let distances = recorded.compactMap(\.km)
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .firstTextBaseline) {
                Label(sport.rawValue, systemImage: sport.symbol).font(.headline)
                Spacer(minLength: 6)
                Text(goal > 0 ? "\(ActivityStore.duration(Double(actual))) of \(ActivityStore.duration(Double(goal)))" : "\(ActivityStore.duration(Double(actual))) recorded")
                  .font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing)
              }
              if goal > 0 {
                ProgressView(value: min(Double(actual) / Double(goal), 1)).tint(Ink.signal)
                  .accessibilityHidden(true)
              }
              if !distances.isEmpty {
                Text("\(ActivitySession.distance(distances.reduce(0, +), sport: sport)) recorded").font(.caption).foregroundStyle(Ink.muted)
              }
            }.accessibilityElement(children: .combine)
          }
          if !otherWorkouts.isEmpty {
            if !sports.isEmpty { Divider() }
            LabeledContent("Other workouts", value: ActivityStore.duration(otherWorkouts.reduce(0) { $0 + $1.minutes }))
          }
        }.panel()
      }
    }
  }
}

private struct WorkoutDetailSheet: View {
  let workout: ActivitySession
  @EnvironmentObject private var journal: Journal
  @State private var editing: PlanBlock?
  @State private var addLog = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 12) {
            Label(workout.date.formatted(date: .abbreviated, time: .shortened), systemImage: workout.sport?.symbol ?? "figure.walk")
              .font(.subheadline.weight(.medium)).foregroundStyle(PerformanceMetric.strain.light)
            Text(workout.name).font(.system(.largeTitle, design: .rounded).bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 10)], alignment: .leading, spacing: 12) {
              detailTile("Duration", value: ActivityStore.duration(workout.minutes), icon: "clock")
              if let bpm = workout.bpm {
                detailTile("Avg. heart rate", value: "\(bpm.whole) bpm", icon: "heart.fill")
              }
              if let km = workout.km, km > 0 {
                detailTile("Distance", value: ActivitySession.distance(km, sport: workout.sport), icon: "point.topleft.down.curvedto.point.bottomright.up")
                detailTile(workout.sport == .bike ? "Avg. speed" : "Avg. pace", value: workout.averagePaceOrSpeed, icon: "speedometer")
              }
            }
          }.foregroundStyle(.white).trainingSurface()

          if let block = journal.sessions.first(where: { $0.workoutID == workout.id }) {
            VStack(alignment: .leading, spacing: 8) {
              Text(block.title).font(.headline)
              if let lifts = block.lifts, !lifts.isEmpty { LiftSummary(lifts: lifts) }
              if let effort = block.effort { Text("Effort · \(effort)/10").font(.subheadline) }
              if !block.detail.isEmpty { Text(block.detail).font(.subheadline).foregroundStyle(Ink.muted) }
              Button("View session log") { editing = block }
            }.panel()
          } else if workout.sport != nil {
            Button(workout.sport == .strength ? "Add sets and effort" : "Add perceived effort") {
              addLog = true
            }.buttonStyle(SolidButton())
          }
          WorkoutTrace(workout: workout)
        }.pageStyle()
      }
      .background(Ink.paper)
      .navigationTitle("Workout").navigationBarTitleDisplayMode(.inline)
      .sheet(item: $editing) { BlockDetail(block: $0, fromWorkout: true) }
      .sheet(isPresented: $addLog) { WorkoutLogSheet(recorded: workout) }
      .toolbar { Button("Done") { dismiss() } }
    }
  }

  private func detailTile(_ title: String, value: String, icon: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(title, systemImage: icon).font(.caption).foregroundStyle(.white.opacity(0.78))
      Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
    }.accessibilityElement(children: .combine)
  }
}

private struct TrajectoryInsightsCard: View {
  @EnvironmentObject var health: ActivityStore

  var body: some View {
    let items = buildTrajectories()
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("Training trends").font(.system(.title3, design: .serif).weight(.medium))
        }
        Spacer()

      }
      if items.isEmpty {
        Text("Share workouts, heart rate, and cardio fitness in Apple Health to see workout intensity, VO₂ max, and resting pulse trends.")
          .font(.subheadline).foregroundStyle(Ink.muted)
      } else {
        ForEach(items, id: \.title) { item in
          Divider()
          HStack(alignment: .center, spacing: 12) {
            Image(systemName: item.icon)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(item.tint)
              .frame(width: 34, height: 34)
              .background(item.tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
              Text(item.title).font(.subheadline.weight(.semibold))
              Text(item.detail).font(.caption).foregroundStyle(Ink.muted)
            }
            Spacer()
            Text(item.badge)
              .font(.caption.weight(.bold).monospacedDigit())
              .foregroundStyle(item.tint)
              .padding(.horizontal, 9).padding(.vertical, 4)
              .background(item.tint.opacity(0.12), in: Capsule())
          }
        }
      }
    }.panel()
  }

  private struct Trajectory {
    let title: String
    let detail: String
    let badge: String
    let icon: String
    let tint: Color
  }

  private func buildTrajectories() -> [Trajectory] {
    var result: [Trajectory] = []
    let now = Date.now
    let cal = Calendar.current
    let twoWeeks = cal.date(byAdding: .day, value: -14, to: now)!
    let fourWeeks = cal.date(byAdding: .day, value: -28, to: now)!

    let recent = health.trainingIntensity(from: twoWeeks, to: now)
    let prior = health.trainingIntensity(from: fourWeeks, to: twoWeeks)
    if recent.measured > 0 {
      let recentMinutes = recent.measured - recent.elevated
      let priorMinutes = prior.measured - prior.elevated
      let detail = prior.measured > 0
        ? "\(ActivityStore.duration(Double(recentMinutes))) in the last 14 days vs \(ActivityStore.duration(Double(priorMinutes))) in the previous 14."
        : "\(ActivityStore.duration(Double(recentMinutes))) measured in the last 14 days."
      let change = priorMinutes > 0 ? Double(recentMinutes - priorMinutes) / Double(priorMinutes) : nil
      result.append(Trajectory(
        title: "Workout time below 80% of max HR",
        detail: detail,
        badge: change.map { $0.formatted(.percent.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0))) } ?? "14 days",
        icon: "heart.fill",
        tint: Ink.forest
      ))
    }

    if let vo2Points = health.trends["Cardio fitness"], let latest = vo2Points.last {
      let earlier = vo2Points.first { $0.date >= cal.date(byAdding: .day, value: -90, to: latest.date)! && $0.date < cal.date(byAdding: .day, value: -14, to: latest.date)! }
      if let earlier {
        let delta = latest.value - earlier.value
        let better = delta >= 0
        result.append(Trajectory(
          title: "VO₂ max",
          detail: "\(latest.value.amount) on \(latest.date.formatted(.dateTime.month(.abbreviated).day())) vs \(earlier.value.amount) mL/kg/min on \(earlier.date.formatted(.dateTime.month(.abbreviated).day())).",
          badge: (better ? "+" : "") + String(format: "%.1f", delta),
          icon: "figure.run",
          tint: better ? Ink.forest : Ink.amber
        ))
      } else {
        result.append(Trajectory(
          title: "VO₂ max",
          detail: "\(HealthMetric.formatted(latest.value, for: "Cardio fitness")) on \(latest.date.formatted(date: .abbreviated, time: .omitted)).",
          badge: String(format: "%.1f", latest.value),
          icon: "figure.run",
          tint: Ink.citrus
        ))
      }
    }

    func compare7vs30(_ key: String, title: String, unit: String, lowerIsBetter: Bool, icon: String) {
      guard let points = health.trends[key], !points.isEmpty else { return }
      let sevenDaysAgo = cal.date(byAdding: .day, value: -7, to: now)!
      let thirtyDaysAgo = cal.date(byAdding: .day, value: -30, to: now)!
      let recent = points.filter { $0.date >= sevenDaysAgo }.map(\.value)
      let baseline = points.filter { $0.date >= thirtyDaysAgo && $0.date < sevenDaysAgo }.map(\.value)
      guard !recent.isEmpty, !baseline.isEmpty else { return }
      let rAvg = recent.reduce(0, +) / Double(recent.count)
      let bAvg = baseline.reduce(0, +) / Double(baseline.count)
      let delta = rAvg - bAvg
      let better = lowerIsBetter ? delta <= 0 : delta >= 0
      let sign = delta >= 0 ? "+" : ""
      result.append(Trajectory(
        title: title,
        detail: "7d avg \(Int(rAvg.rounded())) \(unit) vs \(Int(bAvg.rounded())) \(unit) baseline",
        badge: "\(sign)\(Int(delta.rounded())) \(unit)",
        icon: icon,
        tint: better ? Ink.forest : Ink.amber
      ))
    }

    compare7vs30("Resting heart rate", title: "Resting heart rate", unit: "bpm", lowerIsBetter: true, icon: "heart.fill")
    compare7vs30("Overnight HRV", title: "Overnight HRV", unit: "ms", lowerIsBetter: false, icon: "waveform.path.ecg")

    return result
  }
}

struct RaceSetupView: View {
  @EnvironmentObject private var agenda: AgendaService
  @State private var conflicts: [PlanBlock] = []
  @State private var changed = false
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
          if changed {
            Text("Your schedule changed. Adjust the plan and preview it again.").foregroundStyle(Ink.signal)
          }
          if !conflicts.isEmpty {
            Section("Calendar conflicts · \(conflicts.count)") {
              Text("These sessions overlap busy time. Choose a free slot or adjust the plan.")
              ForEach(conflicts.prefix(5)) { session in
                BlockRow(block: session)
                ForEach(agenda.slots(for: session, after: session.start,
                                     blocks: journal.sessions.filter(\.keepWhenReplanning) + preview), id: \.self) { slot in
                  Button("Move to " + slot.formatted()) {
                    var updated = preview
                    guard let index = updated.firstIndex(where: { $0.id == session.id }) else { return }
                    updated[index].start = slot
                    self.preview = updated.sorted { $0.start < $1.start }
                    conflicts = agenda.calendarConflicts(updated)
                  }
                }
              }
              Button("Adjust schedule") { self.preview = nil }
            }
          }
          Section("Review your training plan") {
            Text("Saving replaces future unpublished program sessions through the end of the plan. Completed, active and published sessions stay in place.")
              .font(.footnote)
            if !agenda.connected { Text("Calendar is disconnected. Only LifeOS sessions were checked.").font(.footnote) }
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
            Stepper("Swim · \(ActivityStore.duration(Double(profile.swim)))", value: $profile.swim, in: 0...600, step: 5)
            Stepper("Ride · \(ActivityStore.duration(Double(profile.bike)))", value: $profile.bike, in: 0...1500, step: 5)
            Stepper("Run · \(ActivityStore.duration(Double(profile.run)))", value: $profile.run, in: 0...900, step: 5)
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
            let proposed = profile.sessions().filter { $0.fits(around: fixed) }
            agenda.refreshAccess()
            conflicts = agenda.calendarConflicts(proposed)
            changed = false
            preview = proposed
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
              let hadAccess = agenda.connected
              agenda.refreshAccess()
              conflicts = agenda.calendarConflicts(preview)
              let fixed = journal.sessions.filter(\.keepWhenReplanning)
              guard !preview.isEmpty, conflicts.isEmpty, !hadAccess || agenda.connected,
                    preview.allSatisfy({ $0.start > .now && $0.fits(around: fixed) })
              else { changed = true; return }
              if journal.change({
                if $0.fuelTargets?.isEmpty == false { $0.reviewFuelTargets = true }
                $0.race = profile
                let retained = ($0.blocks ?? []).filter(\.keepWhenReplanning)
                $0.blocks =
                  retained + preview.filter { $0.start > .now && $0.fits(around: retained) }
              }) {
                dismiss()
              }
            }.disabled(preview.isEmpty || !conflicts.isEmpty || changed)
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
      Text(ActivityStore.duration(Double(block.minutes))).monospacedDigit()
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
  @State private var showWorkout: ActivitySession?
  @State private var editingLifts = false
  @State private var removeLog = false
  @State private var message: String?
  let fromWorkout: Bool
  init(block: PlanBlock, fromWorkout: Bool = false) {
    self.fromWorkout = fromWorkout
    self.block = block
    _date = State(initialValue: block.start)
    _minutes = State(initialValue: block.minutes)
    _publish = State(initialValue: block.eventID != nil)
  }
  var body: some View {
    let current = journal.sessions.first { $0.id == block.id } ?? block
    let matched = health.workouts.first { $0.id == current.workoutID }
    NavigationStack {
      Form {
        Section {
          Label(current.title, systemImage: current.sport.symbol).font(.title2)
          if !current.detail.isEmpty { Text(current.detail) }
          Text(current.start.formatted())
          if current.manuallyLogged != true {
            Text("\(ActivityStore.duration(Double(current.minutes))) planned")
          }
        }
        if current.sport == .strength {
          Section("Strength") {
            if let lifts = current.lifts, !lifts.isEmpty {
              LiftSummary(lifts: lifts)
              ForEach(lifts) { lift in
                LabeledContent(lift.name, value: "\(lift.sets) × \(lift.reps) · \(lift.kg.amount) kg")
              }
            }
            Button("Log sets and reps") { editingLifts = true }
          }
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
            Stepper("Duration · \(ActivityStore.duration(Double(minutes)))", value: $minutes, in: 1...720)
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
                "Match \(w.name) · \(ActivityStore.duration(w.minutes)) · \(w.date.formatted(date:.omitted,time:.shortened))"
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
            if matched == nil, let duration = current.actualMinutes { Text("Recorded duration · \(ActivityStore.duration(Double(duration)))") }
            if let w = matched {
              Text(
                "Apple Health · \(ActivityStore.duration(w.minutes))" + (w.km.map { " · \(ActivitySession.distance($0, sport: w.sport))" } ?? ""))
              if !fromWorkout { Button("Workout details and zones") { showWorkout = w } }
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
        if current.manuallyLogged == true {
          Button("Remove workout log", role: .destructive) { removeLog = true }
            .confirmationDialog("Remove this LifeOS log? Apple Health will stay unchanged.", isPresented: $removeLog) {
              Button("Remove log", role: .destructive) {
                if journal.change({ $0.blocks?.removeAll { $0.id == current.id && $0.manuallyLogged == true } }) { dismiss() }
              }
            }
        }
      }.sheet(item: $showWorkout) { WorkoutDetailSheet(workout: $0) }
       .sheet(isPresented: $editingLifts) { LiftEditor(block: current) }
       .navigationTitle("Session").navigationBarTitleDisplayMode(.inline).toolbar {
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
