import Charts
import HealthKit
import SwiftUI

enum PerformanceMetric: String, CaseIterable, Identifiable {
  case sleep = "Sleep"
  case recovery = "Recovery"
  case strain = "Strain"
  case stress = "Stress"
  var id: Self { self }
  var limit: Double { 100 }
  var tint: Color {
    switch self {
    case .sleep: Ink.sleep
    case .recovery: Ink.forest
    case .strain: Ink.citrus
    case .stress: Ink.amber
    }
  }
}
struct PerformanceReading {
  var value: Double?
  var details: [String]
  var basis: String = ""
  var provisional = false
  var includesEffort = false
}
enum PerformanceMath {
  static func median(_ values: [Double]) -> Double? {
    let v = values.sorted()
    guard !v.isEmpty else { return nil }
    return (v[(v.count - 1) / 2] + v[v.count / 2]) / 2
  }
  static func bounded(_ x: Double) -> Double { min(1, max(0, x)) }
  static func sleep(
    minutes: Double?, offset: Double?, prior: [Double], awake: Double?, wakes: Int?,
    restorativeMinutes: Double? = nil
  ) -> PerformanceReading {
    guard let minutes else { return .init(details: ["No sleep recorded for this night."]) }
    let hasStages = restorativeMinutes != nil && awake != nil && wakes != nil
    let durationWeight = hasStages ? 45.0 : 50.0
    let duration = Int((durationWeight * bounded(minutes / 480)).rounded())
    var details = ["\(duration)/\(Int(durationWeight)) duration · \(ActivityStore.duration(minutes))"]
    var consistency: Int?
    var interruptions: Int?
    var architecture = 0
    if let restorativeMinutes, hasStages {
      let ratio = restorativeMinutes / max(1, minutes)
      architecture = Int((25 * bounded(ratio / 0.40)).rounded())
      let pct = Int((ratio * 100).rounded())
      details.append("\(architecture)/25 restorative stages · \(pct)% Deep + REM")
    }
    if let offset, prior.count >= 3, let usual = median(prior) {
      let distance = abs(offset - usual)
      let maxPts = hasStages ? 15.0 : 30.0
      consistency = Int((maxPts * bounded(1 - min(distance, 1440 - distance) / 150)).rounded())
      details.append("\(consistency!)/\(Int(maxPts)) bedtime consistency · \(prior.count) prior nights")
    } else {
      details.append("Bedtime consistency needs three prior recorded nights.")
    }
    if let awake, let wakes {
      let maxPts = hasStages ? 15.0 : 20.0
      interruptions = Int((maxPts * bounded(1 - awake / 75 - Double(wakes) / 25)).rounded())
      details.append("\(interruptions!)/\(Int(maxPts)) continuity · \(ActivityStore.duration(awake)) awake")
    } else {
      details.append("Sleep stages are needed to estimate continuity.")
    }
    return .init(
      value: consistency.flatMap { c in interruptions.map { Double(duration + architecture + c + $0) } },
      details: details)
  }
  static func strain(load: Double) -> Double { 100 * (1 - exp(-max(0, load) / 110)) }
}

extension ActivityStore {
  func latestPerformance(_ metric: PerformanceMetric, on day: Date, blocks: [PlanBlock]) -> (Date, PerformanceReading) {
    let cal = Calendar.current
    let today = cal.startOfDay(for: day)
    let current = reading(metric, day: today, blocks: blocks)
    func hasReading(_ score: PerformanceReading, on date: Date) -> Bool {
      score.value != nil || (metric == .sleep && dailyIndex["Sleep duration"]?[date] != nil)
    }
    if hasReading(current, on: today) || updated == nil { return (today, current) }
    for offset in 1...7 {
      guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
      let previous = reading(metric, day: date, blocks: blocks)
      if hasReading(previous, on: date) { return (date, previous) }
    }
    return (today, current)
  }

  func reading(_ metric: PerformanceMetric, day: Date, blocks: [PlanBlock]) -> PerformanceReading {
    let cal = Calendar.current
    let date = cal.startOfDay(for: day)
    func value(_ key: String) -> Double? { dailyIndex[key]?[date] }
    func history(_ key: String, days: Int) -> [Double] {
      (1...days).compactMap { n in
        cal.date(byAdding: .day, value: -n, to: date).flatMap { dailyIndex[key]?[$0] }
      }
    }
    switch metric {
    case .sleep:
      let restorative: Double? = {
        let rem = value("REM sleep")
        let deep = value("Deep sleep")
        guard rem != nil || deep != nil else { return nil }
        return (rem ?? 0) + (deep ?? 0)
      }()
      return PerformanceMath.sleep(
        minutes: value("Sleep duration"), offset: value("Sleep onset"),
        prior: history("Sleep onset", days: 13), awake: value("Awake minutes"),
        wakes: value("Awakenings").map(Int.init), restorativeMinutes: restorative)
    case .recovery:
      var weightedSum = 0.0
      var totalWeight = 0.0
      var details: [String] = []
      let hrv = ["Overnight HRV", "Heart rate variability"].first {
        value($0) != nil && history($0, days: 28).count >= 3
      } ?? "Overnight HRV"
      var sources: [String] = []
      var mature = 0
      for (key, name, scale, direction, weight) in [
        (hrv, "HRV", 0.25, 1.0, 0.45),
        ("Resting heart rate", "Resting pulse", 0.12, -1.0, 0.30),
        ("Sleep duration", "Sleep", 0.20, 1.0, 0.25),
      ] {
        let prior = history(key, days: 28).filter { $0 > 0 }
        if let current = value(key), current > 0, prior.count >= 3,
           let usual = PerformanceMath.median(prior) {
          let delta = current - usual
          let component = PerformanceMath.bounded(0.72 + direction * delta / (usual * scale) * 0.25)
          weightedSum += component * weight
          totalWeight += weight
          sources.append(name)
          if prior.count >= 7 { mature += 1 }
          details.append("\(key) · \(HealthMetric.formatted(current, for: key)) recorded, usually \(HealthMetric.formatted(usual, for: key)) (\(prior.count) days).")
        } else if value(key) != nil {
          details.append("\(name) · \(prior.count)/3 earlier days for an initial comparison.")
        } else {
          details.append("\(name) · no reading for this day.")
        }
      }
      guard totalWeight > 0 else {
        return .init(details: details, basis: [hrv, "Resting heart rate", "Sleep duration"].contains { value($0) != nil } ? "Building baseline" : "Needs a reading")
      }
      let early = mature < 2
      let basis = sources.count == 1 ? sources[0] + " estimate" : early ? "Early estimate" : "Personal baseline"
      return .init(value: (100 * weightedSum / totalWeight).rounded(),
                   details: details, basis: basis, provisional: early)
    case .strain:
      var load = value("Heart rate load") ?? 0
      let coverage = Int(value("Heart rate coverage") ?? 0)
      var details = [
        "\(Self.duration(Double(coverage))) with measured heart rate",
        "Higher-intensity minutes carry more weight. Unmeasured minutes only count when a workout has a recorded effort.",
      ]
      let sessions = workoutsByDay[date] ?? []
      let measured = pulseMinutes[date] ?? []
      var counted = Set<Int>()
      for block in blocks
      where block.completed && block.sport != .focus && cal.isDate(block.start, inSameDayAs: date) {
        guard let effort = block.effort else { continue }
        let session = sessions.first { $0.id == block.workoutID }
        let start = Int((session?.date ?? block.start).timeIntervalSince1970 / 60)
        let length = min(
          1440, max(0, Int(session?.minutes ?? Double(block.actualMinutes ?? block.minutes))))
        let uncovered = Set(start..<(start + length)).subtracting(measured).subtracting(counted)
        load += Double(uncovered.count) * pow(Double(effort) / 10, 2) * 3
        counted.formUnion(uncovered)
        if !uncovered.isEmpty {
          details.append("\(block.title) · \(Self.duration(Double(uncovered.count))) at effort \(effort)/10")
        }
      }
      details += sessions.map { "\($0.name) · \(Self.duration($0.minutes))" }
      if coverage > 0 || !counted.isEmpty {
        return .init(value: PerformanceMath.strain(load: load), details: details,
                     basis: counted.isEmpty ? "Heart rate" : coverage > 0 ? "Heart rate and effort" : "Logged effort",
                     includesEffort: !counted.isEmpty)
      }
      // Duration and steps overlap. Use the largest proxy, never sum them.
      let workoutMinutes = sessions.reduce(0) { $0 + max(0, $1.minutes) }
      var movement: [(label: String, load: Double)] = []
      if workoutMinutes > 0 { movement.append(("Workout duration", workoutMinutes)) }
      if let exercise = value("Exercise") { movement.append(("Exercise minutes", exercise)) }
      if let steps = value("Steps") { movement.append(("Step count", steps / 240)) }
      if let proxy = movement.max(by: { $0.load < $1.load }) {
        return .init(value: PerformanceMath.strain(load: proxy.load),
                     details: [proxy.label + " supplied this movement estimate.",
                               "Each exercise or workout minute counts as one load unit. Walking contributes one unit per 240 steps. The largest available total is used once."],
                     basis: "Movement estimate", provisional: true)
      }
      return .init(details: ["Share heart rate, workouts, exercise minutes or steps in Apple Health, or log effort on a completed session."], basis: "Awaiting activity")
    case .stress:
      var weighted = 0.0
      var weights = 0.0
      var details: [String] = []
      if let daytimeHR = value("Daytime stress load"), let coverage = value("Heart rate coverage"), coverage > 20 {
        let hrScore = PerformanceMath.bounded(daytimeHR / 120.0)
        weighted += hrScore * 0.45
        weights += 0.45
        details.append("Daytime heart rate load · \(daytimeHR.whole) units. Heart rate coverage for this day: \(Self.duration(coverage)).")
      }
      let hrvKey = value("Heart rate variability") != nil ? "Heart rate variability" : "Overnight HRV"
      let hrvPrior = history(hrvKey, days: 28).filter { $0 > 0 }
      if let currentHRV = value(hrvKey), currentHRV > 0, hrvPrior.count >= 3, let usualHRV = PerformanceMath.median(hrvPrior) {
        let suppression = PerformanceMath.bounded(0.35 + (usualHRV - currentHRV) / max(1, usualHRV * 0.35) * 0.45)
        weighted += suppression * 0.30
        weights += 0.30
        details.append("HRV · \(currentHRV.amount) ms vs \(usualHRV.amount) ms baseline.")
      }
      let rhrPrior = history("Resting heart rate", days: 28).filter { $0 > 0 }
      if let currentRHR = value("Resting heart rate"), currentRHR > 0, rhrPrior.count >= 3, let usualRHR = PerformanceMath.median(rhrPrior) {
        let elevation = PerformanceMath.bounded(0.30 + (currentRHR - usualRHR) / max(1, usualRHR * 0.12) * 0.45)
        weighted += elevation * 0.25
        weights += 0.25
        details.append("Resting pulse · \(currentRHR.amount) bpm vs \(usualRHR.amount) bpm baseline.")
      }
      guard weights > 0 else {
        return .init(details: ["Share heart rate, HRV, or resting heart rate in Apple Health to estimate daily physiological stress."], basis: "Needs biometrics")
      }
      let score = (100 * weighted / weights).rounded()
      let basis = score >= 75 ? "High autonomic load" : score >= 50 ? "Elevated load" : score >= 25 ? "Moderate load" : "Low physiological stress"
      return .init(value: score, details: details, basis: basis, provisional: weights < 0.55)
    }
  }
  func loadPulse(from start: Date, to end: Date) async -> (
    [String: [DailyReading]], [Date: Set<Int>], [Date: Set<Int>], [Int: Double]
  ) {
    var minutePeaks = [Int: Double]()
    var loads = [Date: Double]()
    var stressLoads = [Date: Double]()
    var coverage = [Date: Set<Int>]()
    var elevated = [Date: Set<Int>]()
    let maxHR = Double(UserDefaults.standard.object(forKey: "training.maxHR") as? Int ?? 185)
    let cal = Calendar.current
    var cursor = start
    while cursor < end && !Task.isCancelled {
      let until = min(end, cal.date(byAdding: .day, value: 14, to: cursor)!)
      let predicate = HKQuery.predicateForSamples(
        withStart: cursor, end: until, options: .strictStartDate)
      let query = HKSampleQueryDescriptor(
        predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)],
        sortDescriptors: [])
      let samples = (try? await query.result(for: store)) ?? []
      var peak = [Int: Double]()
      for s in samples where s.startDate < until {
        let bin = Int(s.startDate.timeIntervalSince1970 / 60)
        peak[bin] = max(
          peak[bin] ?? 0, s.quantity.doubleValue(for: .count().unitDivided(by: .minute())))
      }
      for (bin, bpm) in peak where bpm.isFinite && bpm > 0 {
        minutePeaks[bin] = bpm
        let timestamp = Date(timeIntervalSince1970: Double(bin) * 60)
        let day = cal.startOfDay(for: timestamp)
        coverage[day, default: []].insert(bin)
        if bpm >= 0.80 * maxHR { elevated[day, default: []].insert(bin) }
        let fraction = PerformanceMath.bounded((bpm - 65) / max(1, maxHR - 65))
        loads[day, default: 0] += 3 * fraction * fraction
        let hour = cal.component(.hour, from: timestamp)
        if hour >= 7 && hour < 22 && bpm > 85 && bpm < 0.78 * maxHR {
          stressLoads[day, default: 0] += PerformanceMath.bounded((bpm - 85) / 45)
        }
      }
      cursor = until
    }
    return (
      [
        "Heart rate load": loads.map { DailyReading(date: $0.key, value: $0.value) },
        "Daytime stress load": stressLoads.map { DailyReading(date: $0.key, value: $0.value) },
        "Heart rate coverage": coverage.map {
          DailyReading(date: $0.key, value: Double($0.value.count))
        },
      ], coverage, elevated, minutePeaks
    )
  }
}

private extension PerformanceMetric {
  func number(_ value: Double) -> String {
    value.whole
  }
}

struct ScoreDetail: View {
  var metric: PerformanceMetric
  var day: Date
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var journal: Journal
  @Environment(\.dismiss) var dismiss
  @Environment(\.dynamicTypeSize) private var size
  @State private var range = 30
  var body: some View {
    let blocks = journal.sessions
    let reading = health.reading(metric, day: day, blocks: blocks)
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 18))
          layout {
            PerformanceRing(metric: metric, value: reading.value).frame(width: 96)
            VStack(alignment: .leading, spacing: 5) {
              Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                .font(.caption.weight(.medium)).foregroundStyle(metric.light)
              Text(guidanceTitle(reading)).font(.system(.title3, design: .rounded).bold())
                .fixedSize(horizontal: false, vertical: true)
              if !reading.basis.isEmpty && reading.basis != guidanceTitle(reading) {
                Text(reading.basis).font(.subheadline).foregroundStyle(.white.opacity(0.82))
              }
            }
          }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).trainingSurface()

          if metric == .sleep {
            sleepBreakdown
          } else if metric == .recovery {
            recoveryBreakdown
          } else if metric == .strain {
            StrainHistory(ending: day)
            strainBreakdown(blocks: blocks)
          } else {
            stressBreakdown
          }

          VStack(alignment: .leading, spacing: 10) {
            Kicker("Contributors & notes").foregroundStyle(Ink.muted)
            ForEach(Array(reading.details.enumerated()), id: \.offset) { _, item in
              HStack(alignment: .top, spacing: 8) {
                Circle().fill(metric.tint).frame(width: 6, height: 6).padding(.top, 6)
                Text(item).font(.subheadline)
              }
            }
            if reading.value == nil || reading.provisional || !Calendar.current.isDateInToday(day) {
              Button("Review Health sharing", systemImage: "heart.text.square") {
                Task { await health.connect(metric == .strain ? .training : .recovery) }
              }.font(.subheadline.weight(.semibold)).padding(.top, 4)
            }
          }.panel()

          VStack(alignment: .leading, spacing: 12) {
            HStack {
              Text("\(range)-day trend").font(.system(.title3, design: .serif).weight(.medium))
              Spacer()
            }
            PillSegmentedBar(title: "Score history", options: [7, 30, 90, 365].map { ("\($0) days", $0) }, selection: $range)
            let points = (0..<range).compactMap { offset -> DailyReading? in
              let date = Calendar.current.date(byAdding: .day, value: -offset, to: day)!
              return health.reading(metric, day: date, blocks: blocks).value.map {
                DailyReading(date: date, value: $0)
              }
            }
            if points.isEmpty {
              Text("No scored days in this period.").font(.subheadline).foregroundStyle(Ink.muted)
            } else {
              let avg = points.map(\.value).reduce(0, +) / Double(points.count)
              let peak = points.map(\.value).max() ?? 0
              let stats = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
              stats {
                statBox("Average", value: metric.number(avg))
                statBox("Peak", value: metric.number(peak))
                statBox("Scored", value: "\(points.count)/\(range)d")
              }
              DailyTrace(points: Array(points.reversed()), name: metric.rawValue, tint: metric.tint)
                .chartYScale(domain: 0...metric.limit).frame(height: 170)
            }
          }.panel()
        }.pageStyle()
      }
      .background(Ink.paper)
      .navigationTitle(metric.rawValue).navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Done") { dismiss() } }
    }
  }

  private func guidanceTitle(_ reading: PerformanceReading) -> String {
    guard let value = reading.value else {
      if metric == .sleep, dayValue("Sleep duration") != nil { return "Sleep recorded" }
      return "No score for this day"
    }
    if reading.provisional { return "Estimated " + metric.rawValue.lowercased() }
    switch metric {
    case .recovery:
      return value >= 75 ? "High recovery score" : value >= 45 ? "Moderate recovery score" : "Low recovery score"
    case .sleep:
      return value >= 80 ? "High sleep score" : value >= 55 ? "Moderate sleep score" : "Low sleep score"
    case .strain:
      return value >= 67 ? "High strain" : value >= 38 ? "Moderate strain" : "Low strain"
    case .stress: return "Physiological stress estimate"
    }
  }

  private func statBox(_ label: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(Ink.muted)
      Text(value).font(.headline.monospacedDigit())
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(Ink.raised, in: RoundedRectangle(cornerRadius: 10))
  }

  private func dayValue(_ key: String) -> Double? {
    health.dailyIndex[key]?[Calendar.current.startOfDay(for: day)]
  }

  private func baseline(_ key: String, days: Int = 28) -> Double? {
    let cal = Calendar.current
    let anchor = cal.startOfDay(for: day)
    let values = (1...days).compactMap { cal.date(byAdding: .day, value: -$0, to: anchor).flatMap { health.dailyIndex[key]?[$0] } }.filter { $0 > 0 }
    return PerformanceMath.median(values)
  }

  @ViewBuilder private var sleepBreakdown: some View {
    let total = dayValue("Sleep duration")
    let rem = dayValue("REM sleep")
    let deep = dayValue("Deep sleep")
    let core = dayValue("Core sleep")
    let awake = dayValue("Awake minutes")
    VStack(alignment: .leading, spacing: 12) {
      Kicker("Sleep architecture").foregroundStyle(Ink.muted)
      if let total {
        HStack(alignment: .firstTextBaseline) {
          Text(ActivityStore.duration(total)).font(.system(.title, design: .serif).weight(.medium))
          Spacer()
          Text("Score target 8h").font(.caption).foregroundStyle(Ink.muted)
        }
        ProgressView(value: min(1, total / 480)).tint(Ink.sleep)
      }
      if rem != nil || deep != nil || core != nil {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], alignment: .leading, spacing: 10) {
          stageCard("REM", minutes: rem, tint: Ink.sleep)
          stageCard("Deep", minutes: deep, tint: Ink.citrus)
          stageCard("Core", minutes: core, tint: Ink.forest)
          stageCard("Awake", minutes: awake, tint: Ink.amber)
        }
      } else {
        Text("Wear your watch to bed for REM, Deep, and Core sleep stage breakdowns.")
          .font(.subheadline).foregroundStyle(Ink.muted)
      }
    }.panel()
  }

  private func stageCard(_ name: String, minutes: Double?, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 4) {
        Circle().fill(tint).frame(width: 7, height: 7)
        Text(name).font(.caption).foregroundStyle(Ink.muted)
      }
      Text(minutes.map { ActivityStore.duration($0) } ?? "—")
        .font(.subheadline.weight(.semibold).monospacedDigit())
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(Ink.raised, in: RoundedRectangle(cornerRadius: 10))
  }

  @ViewBuilder private var recoveryBreakdown: some View {
    let hrvKey = dayValue("Overnight HRV") != nil ? "Overnight HRV" : "Heart rate variability"
    let hrv = dayValue(hrvKey)
    let hrvBase = baseline(hrvKey)
    let rhr = dayValue("Resting heart rate")
    let rhrBase = baseline("Resting heart rate")
    let sleep = dayValue("Sleep duration")
    VStack(alignment: .leading, spacing: 12) {
      Kicker("Biometrics vs 28-day baseline").foregroundStyle(Ink.muted)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], alignment: .leading, spacing: 10) {
        biometricCard("HRV", current: hrv.map { "\(Int($0.rounded())) ms" }, baseline: hrvBase.map { "Usual \(Int($0.rounded())) ms" })
        biometricCard("Resting HR", current: rhr.map { "\(Int($0.rounded())) bpm" }, baseline: rhrBase.map { "Usual \(Int($0.rounded())) bpm" })
        biometricCard("Sleep", current: sleep.map { ActivityStore.duration($0) }, baseline: baseline("Sleep duration").map { "Usual \(ActivityStore.duration($0))" })
      }
    }.panel()
  }

  private func biometricCard(_ title: String, current: String?, baseline: String?) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.caption).foregroundStyle(Ink.muted)
      Text(current ?? "—").font(.headline.monospacedDigit())
      if let baseline {
        Text(baseline).font(.caption2).foregroundStyle(Ink.muted).lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(10)
    .background(Ink.raised, in: RoundedRectangle(cornerRadius: 10))
  }

  @ViewBuilder private func strainBreakdown(blocks: [PlanBlock]) -> some View {
    let date = Calendar.current.startOfDay(for: day)
    let sessions = health.workoutsByDay[date] ?? []
    let steps = dayValue("Steps")
    let active = dayValue("Active energy")
    let exercise = dayValue("Exercise")
    VStack(alignment: .leading, spacing: 12) {
      Kicker("Daily load & movement").foregroundStyle(Ink.muted)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], alignment: .leading, spacing: 10) {
        biometricCard("Exercise", current: exercise.map { ActivityStore.duration($0) }, baseline: nil)
        biometricCard("Active", current: active.map { "\(Int($0.rounded())) kcal" }, baseline: nil)
        biometricCard("Steps", current: steps.map { Int($0.rounded()).formatted() }, baseline: nil)
      }
      if !sessions.isEmpty {
        Divider()
        Text("Workouts").font(.subheadline.weight(.semibold))
        ForEach(sessions) { w in
          HStack {
            Image(systemName: w.sport?.symbol ?? "figure.run").foregroundStyle(Ink.citrus)
            Text(w.name).font(.subheadline)
            Spacer()
            Text(ActivityStore.duration(w.minutes)).font(.subheadline.monospacedDigit()).foregroundStyle(Ink.muted)
          }
        }
      }
    }.panel()
  }

  @ViewBuilder private var stressBreakdown: some View {
    let daytime = dayValue("Daytime stress load")
    let hrvKey = dayValue("Heart rate variability") != nil ? "Heart rate variability" : "Overnight HRV"
    let hrv = dayValue(hrvKey)
    let rhr = dayValue("Resting heart rate")
    VStack(alignment: .leading, spacing: 12) {
      Kicker("Autonomic stress signals").foregroundStyle(Ink.muted)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], alignment: .leading, spacing: 10) {
        biometricCard("Daytime HR load", current: daytime.map { "\($0.whole) units" }, baseline: nil)
        biometricCard("HRV", current: hrv.map { "\(Int($0.rounded())) ms" }, baseline: baseline(hrvKey).map { "Usual \(Int($0.rounded())) ms" })
        biometricCard("Resting HR", current: rhr.map { "\(Int($0.rounded())) bpm" }, baseline: baseline("Resting heart rate").map { "Usual \(Int($0.rounded())) bpm" })
      }
    }.panel()
  }
}

struct FitnessAgeCard: View {
  @State private var showing = false
  var body: some View {
    Button {
      showing = true
    } label: {
      HStack {
        Image(systemName: "figure.run").font(.title2).foregroundStyle(Ink.signal).frame(width: 32).accessibilityHidden(true)
        VStack(alignment: .leading) {
          Text("Fitness age").font(.headline)
          Text("Your cardio fitness over time").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Ink.muted)
      }.panel()
    }.buttonStyle(.plain).sheet(isPresented: $showing) {
      NavigationStack {
        ScrollView { FitnessAgeView().pageStyle() }.navigationTitle("Fitness age").toolbar {
          Button("Done") { showing = false }
        }
      }
    }
  }
}
struct FitnessAgeView: View {
  @EnvironmentObject var health: ActivityStore
  @AppStorage("fitness.reference") var reference = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Cardio fitness reference").font(.headline)
      Picker("Reference group", selection: $reference) {
        Text("Choose").tag("")
        Text("Women").tag("Women")
        Text("Men").tag("Men")
      }.pickerStyle(.segmented)
      let points = health.trends["Cardio fitness"] ?? []
      if !reference.isEmpty, let last = points.last,
        last.date >= Calendar.current.date(byAdding: .day, value: -90, to: .now)!
      {
        let medians =
          reference == "Men"
          ? [48.0, 42.4, 37.8, 32.6, 28.2, 24.4] : [37.6, 30.2, 26.7, 23.4, 20.0, 18.3]
        let decade =
          20 + 10
          * (medians.indices.min { abs(medians[$0] - last.value) < abs(medians[$1] - last.value) }
            ?? 0)
        ZStack {
          Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 6
            let disc = Path(
              ellipseIn: CGRect(
                x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.fill(
              disc,
              with: .radialGradient(
                Gradient(colors: [
                  Color.black, Color(red: 0.01, green: 0.12, blue: 0.10),
                  Color(red: 0.01, green: 0.28, blue: 0.19),
                ]), center: center, startRadius: radius * 0.25, endRadius: radius))
            for i in 0..<530 {
              let angle = Double(i) * 2.399963
              let fraction = Double((i * 173) % 529) / 529
              let r = radius * (0.60 + 0.40 * sqrt(fraction))
              let dot = CGFloat(i.isMultiple(of: 7) ? 1.7 : 1.0)
              let frame = CGRect(
                x: center.x + cos(angle) * r, y: center.y + sin(angle) * r, width: dot, height: dot)
              context.fill(
                Path(ellipseIn: frame), with: .color(.mint.opacity(0.22 + 0.70 * fraction)))
            }
            context.stroke(disc, with: .color(.mint.opacity(0.75)), lineWidth: 1)
          }.accessibilityHidden(true)
          VStack {
            Text("\(decade)–\(decade+9)").font(.largeTitle.bold().monospacedDigit())
            Text("years").font(.caption)
          }.foregroundStyle(.white)
        }.frame(width: 202, height: 202).frame(maxWidth: .infinity)
        Text(
          "VO₂ max \(HealthMetric.formatted(last.value, for: "Cardio fitness")) · \(last.date.formatted(date:.abbreviated,time:.omitted))")
        Chart(points) { p in
          PointMark(x: .value("Day", p.date), y: .value("VO₂ max (mL/kg/min)", p.value)).foregroundStyle(.mint)
        }.chartYAxisLabel("mL/kg/min").frame(height: 78)
        Text(
          "Closest decade by median treadmill fitness in the FRIEND adult reference group. Watch VO₂ max is an estimate."
        ).font(.caption)
        Link(
          "FRIEND reference data",
          destination: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC4919021/")!)
      } else {
        Text("Choose a reference group and share a cardio fitness reading from the last 90 days.")
          .font(.callout)
      }
    }.panel()
  }
}

struct VitalsGridCard: View {
  @EnvironmentObject var health: ActivityStore

  var body: some View {
    let hrv = [latest("Overnight HRV"), latest("Heart rate variability")].compactMap { $0 }.max { $0.date < $1.date }
    let rhr = latest("Resting heart rate")
    let resp = latest("Breathing rate")
    let vo2 = latest("Cardio fitness")
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Kicker("Biometrics").foregroundStyle(Ink.muted)
        Text("Vitals at a glance").font(.system(.title3, design: .serif).weight(.medium))
      }
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
        vitalTile("HRV", value: hrv.map { "\(Int($0.value.rounded())) ms" }, date: hrv?.date, icon: "waveform.path.ecg", tint: Ink.forest)
        vitalTile("Resting HR", value: rhr.map { "\(Int($0.value.rounded())) bpm" }, date: rhr?.date, icon: "heart.fill", tint: Ink.signal)
        vitalTile("Breathing rate", value: resp.map { HealthMetric.formatted($0.value, for: "Breathing rate") }, date: resp?.date, icon: "lungs.fill", tint: Ink.citrus)
        vitalTile("VO₂ max", value: vo2.map { HealthMetric.formatted($0.value, for: "Cardio fitness") }, date: vo2?.date, icon: "figure.run", tint: Ink.sleep)
      }
    }.panel()
  }

  private func latest(_ key: String) -> DailyReading? {
    health.trends[key]?.last
  }

  private func vitalTile(_ title: String, value: String?, date: Date?, icon: String, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(tint)
        Text(title).font(.caption).foregroundStyle(Ink.muted)
      }
      Text(value ?? "—").font(.headline.monospacedDigit())
      Text(date.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "No data")
        .font(.caption2).foregroundStyle(Ink.muted)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Ink.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

struct LifeOSBriefCard: View {
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var board: PhoneTasks
  var onAsk: (() -> Void)? = nil

  var body: some View {
    let insights = buildInsights()
    if !insights.bullets.isEmpty || insights.headline != nil {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "sparkles")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Ink.heroAccent)
          Kicker("Daily brief").foregroundStyle(Ink.heroAccent)
          Spacer()
          if let onAsk {
            Button(action: onAsk) {
              Text("Ask AI")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(Ink.hero)
                .background(Ink.heroAccent, in: Capsule())
            }.buttonStyle(.plain)
          }
        }
        Text(insights.headline ?? "Your day so far")
          .font(.system(.title3, design: .serif).weight(.medium))
          .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 6) {
          ForEach(insights.bullets, id: \.self) { line in
            HStack(alignment: .top, spacing: 8) {
              Circle().fill(Ink.heroAccent).frame(width: 5, height: 5).padding(.top, 6)
              Text(line)
                .font(.caption)
                .foregroundStyle(Ink.onHero.opacity(0.84))
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
      }
      .heroSurface(cornerRadius: 20)
    }
  }

  private func buildInsights() -> (headline: String?, bullets: [String]) {
    let today = Calendar.current.startOfDay(for: .now)
    let recovery = health.reading(.recovery, day: today, blocks: journal.sessions)
    let strain = health.reading(.strain, day: today, blocks: journal.sessions)
    let stress = health.reading(.stress, day: today, blocks: journal.sessions)
    let tasks = board.today(on: today)

    let headline: String?
    if let score = recovery.value {
      headline = "\(recovery.provisional ? "Estimated recovery" : "Recovery score") · \(score.whole)/100"
    } else if board.ready && board.issue == nil && !tasks.isEmpty {
      headline = "\(tasks.count) \(tasks.count == 1 ? "task" : "tasks") left today"
    } else {
      headline = nil
    }

    var bullets: [String] = []
    if let minutes = health.dailyIndex["Sleep duration"]?[today] {
      let score = health.reading(.sleep, day: today, blocks: journal.sessions).value
      bullets.append("Last night’s sleep · " + ActivityStore.duration(minutes) + (score.map { " · score \($0.whole)/100" } ?? ""))
    }
    if let value = strain.value {
      let label = strain.provisional ? "Estimated strain" : "Strain"
      bullets.append("\(label) · \(PerformanceMetric.strain.number(value))/100")
    }
    if let value = stress.value {
      bullets.append("Estimated physiological stress · \(value.whole)/100")
    }

    let cal = Calendar.current
    let twoWeeksAgo = cal.date(byAdding: .day, value: -14, to: today)!
    let fourWeeksAgo = cal.date(byAdding: .day, value: -28, to: today)!
    let recentVol = health.workouts.filter { $0.date >= twoWeeksAgo && $0.date < today }.reduce(0) { $0 + $1.minutes }
    let priorVol = health.workouts.filter { $0.date >= fourWeeksAgo && $0.date < twoWeeksAgo }.reduce(0) { $0 + $1.minutes }
    if recentVol > 0 && priorVol > 0 {
      let deltaPct = Int(((recentVol - priorVol) / priorVol * 100).rounded())
      if deltaPct >= 5 {
        bullets.append("Recorded workout time rose \(deltaPct)% over the last two complete weeks compared with the previous two.")
      } else if deltaPct <= -10 {
        bullets.append("Recorded workout time was \(abs(deltaPct))% lower over the last two complete weeks compared with the previous two.")
      }
    }

    let entries = journal.entries(on: today)
    let energy = LoggedEnergy(entries)
    if energy.isPartial {
      bullets.append(energy.calories.map { "\($0.whole) known kcal logged. Some foods are missing calories." }
        ?? "Calories are unavailable for today’s food entries.")
    } else if let calories = energy.calories, let goal = journal.data.goal(on: today) {
      let cals = Int(calories.rounded())
      let left = goal - cals
      bullets.append(left >= 0 ? "\(cals) kcal logged · \(left) kcal remaining." : "\(cals) kcal logged (\(abs(left)) kcal over goal).")
    } else if let calories = energy.calories {
      bullets.append("\(calories.whole) kcal logged today.")
    }

    let focus = journal.focusMinutesToday(today)
    if focus.sessions > 0 {
      bullets.append("\(ActivityStore.duration(focus.minutes)) focused across \(focus.sessions) \(focus.sessions == 1 ? "session" : "sessions").")
    }

    return (headline, bullets)
  }
}
