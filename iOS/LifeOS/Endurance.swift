import SwiftUI

struct TrainingExposure: Codable {
  var date: Date
  var sport: Sport
  var hard: Bool
}
extension PlanBlock {
  var keepWhenReplanning: Bool {
    completed || start <= .now || eventID != nil || sport == .focus || startedAt != nil
      || !isProgramSession
  }
  func fits(around retained: [PlanBlock]) -> Bool {
    !retained.contains { $0.start < end && $0.end > start }
  }
  var isProgramSession: Bool {
    qualityMinutes != nil
      || ["Base · ", "Build · ", "Recovery · ", "Taper · "].contains { title.hasPrefix($0) }
  }
}
extension ActivityStore {
  func trainingIntensity(from cutoff: Date, to end: Date) -> (measured: Int, elevated: Int) {
    let calendar = Calendar.current
    var used = Set<Int>()
    var hard = Set<Int>()
    for w in workouts where w.date < end && [.swim, .bike, .run].contains(w.sport) {
      let start = max(w.date, cutoff)
      let finish = min(w.date.addingTimeInterval(w.minutes * 60), end)
      guard start < finish else { continue }
      let bins = Int(floor(start.timeIntervalSince1970 / 60))..<Int(ceil(finish.timeIntervalSince1970 / 60))
      var day = calendar.startOfDay(for: start)
      while day < finish {
        let measured = (pulseMinutes[day] ?? []).filter { bins.contains($0) }
        used.formUnion(measured)
        hard.formUnion(measured.intersection(elevatedMinutes[day] ?? []))
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
        day = next
      }
    }
    return (used.count, hard.count)
  }
}
extension RaceProfile {
  var discipline: String { focusSport ?? "Triathlon" }
  var goalTitle: String {
    openGoal == true
      ? "\(discipline) fitness"
      : discipline == "Triathlon" ? "IRONMAN \(distance)" : "\(discipline) race"
  }
  func schedule(from now: Date, calendar: Calendar) -> [PlanBlock] {
    guard issue(from: now) == nil else { return [] }
    let start = calendar.startOfDay(for: now)
    let horizon = calendar.dateComponents([.day], from: start, to: raceDate).day ?? 0
    guard (1...1100).contains(horizon) else { return [] }
    let selected = Sport(rawValue: discipline)
    let otherDays = days.subtracting([longDay]).sorted()
    let sports: [Sport] = [.swim, .run, .bike, .run, .swim, .bike]
    var blocks = [PlanBlock]()
    var eligible = 0
    let prior = recentEfforts ?? []
    var rolling = prior.filter { selected == nil || $0.sport == selected }
    var lastHard = prior.filter(\.hard).map(\.date).max()
    let targets: [Sport: Int] = [.swim: swim, .bike: bike, .run: run]
    func sport(for weekday: Int) -> Sport {
      selected ?? (weekday == longDay ? .bike : sports[otherDays.firstIndex(of: weekday) ?? 0])
    }
    let frequencies = Dictionary(grouping: days, by: sport(for:)).mapValues(\.count)
    for offset in 0..<horizon {
      guard let day = calendar.date(byAdding: .day, value: offset, to: start),
        let time = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: day),
        time > now
      else { continue }
      let weekday = calendar.component(.weekday, from: time)
      guard days.contains(weekday) else { continue }
      let sport = sport(for: weekday)
      let week = offset / 7
      let count = frequencies[sport] ?? 1
      let baseline = targets[sport] ?? 0
      let taper = openGoal != true && horizon - offset <= 14
      let down = week % 4 == 3 || (week == 0 && recoveryWeek == true)
      let phase = taper ? "Taper" : down ? "Recovery" : week < 3 ? "Base" : "Build"
      let weekly = baseline == 0 ? 12 * count : baseline
      let growth = min(1.8, pow(1.045, Double(week - week / 4)))
      let long = weekday == longDay
      let volumeShare =
        selected == nil || count == 1
        ? 1 / Double(count)
        : (long ? 1.30 : (Double(count) - 1.30) / Double(count - 1)) / Double(count)
      let budgetShare = long ? 1.25 : (Double(days.count) - 1.25) / Double(max(1, days.count - 1))
      let duration = min(
        Double(hours * 60) * budgetShare / Double(days.count), Double(weekly) * growth * volumeShare
      )
      let minutes = max(1, Int(duration * (taper ? 0.55 : down ? 0.72 : 1)))
      let experienced = baseline >= 40 && !(sport == .swim && learning)
      if !down && !taper { eligible += 1 }
      let cutoff = calendar.date(byAdding: .day, value: -28, to: time)!
      rolling.removeAll { $0.date < cutoff }
      let hasRoom = rolling.filter(\.hard).count < (rolling.count + 1) / 5
      let hard =
        hasRoom && (week > 0 || !prior.isEmpty) && experienced && minutes >= 20 && !down && !taper
        && eligible >= 5 && !long
        && (lastHard.map { time.timeIntervalSince($0) >= 48 * 3600 } ?? true)
      rolling.append(TrainingExposure(date: time, sport: sport, hard: hard))
      if hard {
        eligible = 0
        lastHard = time
      }
      let work = hard ? max(1, min(6, (minutes - 10) / 4)) : 0
      let session: String
      if hard {
        let mode =
          sport == .swim
          ? "strong swim" : sport == .bike ? "firm seated effort" : "brisk controlled run"
        session =
          "Warm up 5 min. Do \(work) × (2 min \(mode), 2 min easy). Finish easy for the remaining \(minutes-5-4*work) min."
      } else {
        switch sport {
        case .swim:
          session =
            "Swim easy 25–50 m repeats. Alternate technique drills and relaxed lengths; rest as needed."
        case .bike:
          session = "Ride at conversational effort on a manageable route. Start and finish easily."
        default:
          session = "Run at conversational effort. Use walk breaks to keep breathing comfortable."
        }
      }
      let reason =
        down
        ? "Reduced volume gives you a recovery week."
        : taper
          ? "Reduced volume keeps you fresh for race day."
          : hard
            ? "This adds a quality session after easy work and spacing from the last hard day."
            : "Easy volume builds aerobic capacity within your weekly time budget."
      let name = hard ? "Intervals" : long ? "Long" : "Easy"
      blocks.append(
        PlanBlock(
          title: "\(phase) · \(name) \(sport.rawValue.lowercased())", sport: sport, start: time,
          minutes: minutes,
          detail:
            "\(session)\n\n\(reason) Starting volume: \(ActivityStore.duration(Double(baseline))) per week of \(sport.rawValue.lowercased()).",
          qualityMinutes: work * 2))
    }
    return blocks
  }
  mutating func useHistory(
    workouts: [ActivitySession], blocks: [PlanBlock], now: Date = .now, referenceMax: Int = 185
  )
    -> String
  {
    let end = Calendar.current.startOfDay(for: now)
    let start = Calendar.current.date(byAdding: .day, value: -42, to: end)!
    var totals = [Sport: Double]()
    var dates = [Sport: [Date]]()
    var efforts = [TrainingExposure]()
    let ratings = Dictionary(
      blocks.compactMap { b -> (UUID, Int)? in
        guard let id = b.workoutID, let effort = b.effort else { return nil }
        return (id, effort)
      }, uniquingKeysWith: { _, new in new })
    for w in workouts where w.date >= start && w.date <= now {
      guard let sport = w.sport, [.swim, .bike, .run].contains(sport) else { continue }
      if let hard = ratings[w.id].map({ $0 >= 7 })
        ?? w.bpm.map({ $0 >= 0.80 * Double(referenceMax) })
      {
        efforts.append(TrainingExposure(date: w.date, sport: sport, hard: hard))
      }
    }
    let linked = Set(workouts.map(\.id))
    for b in blocks
    where b.completed && b.start >= start && b.start <= now
      && [.swim, .bike, .run].contains(b.sport) && !(b.workoutID.map(linked.contains) ?? false)
    {
      if let effort = b.effort {
        efforts.append(TrainingExposure(date: b.start, sport: b.sport, hard: effort >= 7))
      }
    }
    recentEfforts = efforts

    for w in workouts where w.date >= start && w.date < end {
      guard let sport = w.sport else { continue }
      totals[sport, default: 0] += w.minutes
      dates[sport, default: []].append(w.date)
    }
    for b in blocks
    where b.completed && b.start >= start && b.start < end
      && !(b.workoutID.map(linked.contains) ?? false)
    {
      totals[b.sport, default: 0] += Double(b.actualMinutes ?? b.minutes)
      dates[b.sport, default: []].append(b.start)
    }
    var messages = [String]()
    for sport in [Sport.swim, .bike, .run] {
      guard let recorded = dates[sport], let first = recorded.min(), let last = recorded.max(),
        recorded.count >= 3,
        end.timeIntervalSince(first) >= 14 * 86400
      else { continue }
      let weeks = max(3, min(6, ceil(end.timeIntervalSince(first) / (7 * 86400))))
      let missed = end.timeIntervalSince(last) > 14 * 86400
      let minutes = Int((totals[sport, default: 0] / weeks * (missed ? 0.7 : 1)).rounded())
      switch sport {
      case .swim: swim = minutes
      case .bike: bike = minutes
      default: run = minutes
      }
      messages.append(
        "\(sport.rawValue) · \(ActivityStore.duration(Double(minutes))) per week from \(recorded.count) sessions\(missed ? ", reduced after time away" : "")"
      )
    }
    return messages.isEmpty
      ? "Enter your recent weekly training time. Week one establishes a baseline."
      : messages.joined(separator: "\n")
  }
}

struct FuelPlanView: View {
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var health: ActivityStore
  @AppStorage("SavorWeightUnit") private var pounds = false
  @State private var target = ""
  @State private var height = ""
  @AppStorage("fuel.adult") private var adult = false
  var body: some View {
    let advice = FuelAdvice(data: journal.data, weights: health.trends["Weight"] ?? [], date: .now, pounds: pounds)
    let goal = try? Double(target, format: .number, lenient: false)
    let centimeters = try? Double(height, format: .number, lenient: false)
    Form {
      Section("Weight goal") {
        TextField(pounds ? "Goal weight in pounds" : "Goal weight in kilograms", text: $target)
          .keyboardType(.decimalPad)
        TextField("Height in centimeters", text: $height).keyboardType(.decimalPad)
        Button("Save weight goal") {
          if let n = goal, let cm = centimeters {
            journal.change {
              $0.weightGoal = pounds ? n / 2.20462 : n
              $0.heightCM = cm
              $0.fuelTargets = nil; $0.reviewFuelTargets = false
            }
          }
        }.disabled(
          !(1...1500).contains(goal ?? 0) || !(100...250).contains(centimeters ?? 0))
        Toggle("I am 18 or older", isOn: $adult)
      }
      Section("This week") {
        Text(adult ? advice.reason : "Daily weight-loss targets are available for adults.")
      }
      if adult && journal.data.weightGoal != nil {
        ForEach(advice.days, id: \.date) { day in
          LabeledContent(
            day.date.formatted(.dateTime.weekday(.wide)), value: "\(day.calories) calories")
          Text(day.reason).font(.caption)
        }
        if !advice.days.isEmpty {
          Button("Use these daily goals") {
            journal.change {
              $0.reviewFuelTargets = false
              $0.fuelTargets = Dictionary(
                uniqueKeysWithValues: advice.days.map {
                  (PlanningLane.dayKey($0.date), $0.calories)
                })
            }
          }
        }
      }
    }.navigationTitle("Training & weight goal").onAppear {
      height = journal.data.heightCM?.amount ?? ""
      target = journal.data.weightGoal.map { (pounds ? $0 * 2.20462 : $0).amount } ?? ""
    }.onChange(of: adult) { _, enabled in if !enabled { journal.change { $0.fuelTargets = nil; $0.reviewFuelTargets = false } } }
  }
}
struct FuelAdvice {
  struct Day {
    var date: Date
    var calories: Int
    var reason: String
  }
  var days = [Day]()
  var reason: String
  init(data: JournalData, weights: [DailyReading], date: Date, pounds: Bool = false) {
    let cal = Calendar.current
    let today = cal.startOfDay(for: date)
    // Anchor to the week so everyday fluctuations do not ratchet down the target.
    let review = PlanningLane.weekStart(today)
    let start = cal.date(byAdding: .day, value: -14, to: review)!
    let middle = cal.date(byAdding: .day, value: -7, to: review)!
    let groups = Dictionary(grouping: data.entries.filter { $0.date >= start && $0.date < review })
    { cal.startOfDay(for: $0.date) }
    let complete = groups.values.filter { entries in
      Set(entries.map(\.meal)).count >= 3 && !entries.contains(where: \.unknownEnergy)
    }
    var mass = Dictionary(grouping: weights.filter { $0.date >= start && $0.date < review }) {
      cal.startOfDay(for: $0.date)
    }.compactMapValues { PerformanceMath.median($0.map(\.value)) }
    for w in data.weights where w.date >= start && w.date < review {
      mass[cal.startOfDay(for: w.date)] = w.kg
    }
    let early = mass.filter { $0.key < middle }.map(\.value)
    let late = mass.filter { $0.key >= middle }.map(\.value)
    guard let goal = data.weightGoal, complete.count >= 10, early.count >= 2, late.count >= 2,
      let a = PerformanceMath.median(early), let b = PerformanceMath.median(late), a > 0
    else {
      reason =
        "For a weekly review, set a goal, log three meals on 10 of the preceding 14 days, and weigh in twice each week. Fuel long and hard sessions as planned."
      return
    }
    guard let cm = data.heightCM, (100...250).contains(cm), min(goal, b) / pow(cm / 100, 2) >= 18.5
    else {
      reason =
        "Enter your height and a goal in the adult reference range before setting a calorie reduction."
      return
    }
    let intake =
      complete.reduce(0.0) { $0 + $1.reduce(0) { $0 + $1.energy } } / Double(complete.count)
    let falling = b < a * 0.9975
    guard intake >= 2000 && b >= a * 0.99 else {
      reason =
        "Your recent intake or rate of loss calls for an individual fueling review. Keep fueling training; a sports dietitian can help set an appropriate target."
      return
    }
    reason =
      "Review based on \(complete.count) logged days and two weekly weight medians (\(HealthMetric.formatted(a, for: "Weight", pounds: pounds)) → \(HealthMetric.formatted(b, for: "Weight", pounds: pounds)))."
    for offset in 0..<7 {
      let day = cal.date(byAdding: .day, value: offset, to: review)!
      let sessions = (data.blocks ?? []).filter {
        $0.sport != .focus && cal.isDate($0.start, inSameDayAs: day)
      }
      let demanding =
        sessions.reduce(0) { $0 + $1.minutes } >= 60
        || sessions.contains { ($0.qualityMinutes ?? 0) > 0 || ($0.effort ?? 0) >= 7 }
      let adjust = demanding || falling || b <= goal ? 0 : min(200, intake * 0.06)
      days.append(
        Day(
          date: day, calories: Int(((intake - adjust) / 25).rounded()) * 25,
          reason: demanding
            ? "Protect fueling for your long or intense session. Add session-specific fuel as needed."
            : adjust > 0
              ? "Small reduction on an easier day."
              : "Maintain recent intake while monitoring your trend."))
    }
  }
}
