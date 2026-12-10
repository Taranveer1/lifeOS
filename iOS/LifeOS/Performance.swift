import Charts
import HealthKit
import SwiftUI

enum PerformanceMetric: String, CaseIterable, Identifiable {
  case sleep = "Sleep"
  case recovery = "Recovery"
  case strain = "Strain"
  var id: Self { self }
  var limit: Double { self == .strain ? 21 : 100 }
  var tint: Color {
    switch self {
    case .sleep: Ink.sleep
    case .recovery: Ink.forest
    case .strain: Ink.citrus
    }
  }
}
struct PerformanceReading {
  var value: Double?
  var details: [String]
  var basis: String = ""
  var provisional = false
}
enum PerformanceMath {
  static func median(_ values: [Double]) -> Double? {
    let v = values.sorted()
    guard !v.isEmpty else { return nil }
    return (v[(v.count - 1) / 2] + v[v.count / 2]) / 2
  }
  static func bounded(_ x: Double) -> Double { min(1, max(0, x)) }
  static func sleep(minutes: Double?, offset: Double?, prior: [Double], awake: Double?, wakes: Int?)
    -> PerformanceReading
  {
    guard let minutes else { return .init(details: ["No sleep recorded for this night."]) }
    let duration = Int((50 * bounded(minutes / 480)).rounded())
    var details = ["\(duration)/50 duration · \(ActivityStore.duration(minutes))"]
    var consistency: Int?
    var interruptions: Int?
    if let offset, prior.count >= 3, let usual = median(prior) {
      let distance = abs(offset - usual)
      consistency = Int((30 * bounded(1 - min(distance, 1440 - distance) / 180)).rounded())
      details.append("\(consistency!)/30 bedtime consistency · \(prior.count) prior nights")
    } else {
      details.append("Bedtime consistency needs three prior recorded nights.")
    }
    if let awake, let wakes {
      interruptions = Int((20 * bounded(1 - awake / 90 - Double(wakes) / 30)).rounded())
      details.append("\(interruptions!)/20 interruptions · \(Int(awake)) min awake")
    } else {
      details.append("Sleep stages are needed to estimate interruptions.")
    }
    return .init(
      value: consistency.flatMap { c in interruptions.map { Double(duration + c + $0) } },
      details: details)
  }
  static func strain(load: Double) -> Double { 21 * (1 - exp(-max(0, load) / 110)) }
}

extension ActivityStore {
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
      return PerformanceMath.sleep(
        minutes: value("Sleep duration"), offset: value("Sleep onset"),
        prior: history("Sleep onset", days: 13), awake: value("Awake minutes"),
        wakes: value("Awakenings").map(Int.init))
    case .recovery:
      var parts: [Double] = []
      var details: [String] = []
      // Use daily HRV only when the overnight series lacks a comparable personal baseline.
      let hrv = ["Overnight HRV", "Heart rate variability"].first {
        value($0) != nil && history($0, days: 28).count >= 3
      } ?? "Overnight HRV"
      var sources: [String] = []
      var mature = 0
      for (key, name, unit, scale, direction) in [
        (hrv, "HRV", "ms", 0.25, 1.0), ("Resting heart rate", "Resting pulse", "bpm", 0.12, -1.0),
        ("Sleep duration", "Sleep", "min", 0.20, 1.0),
      ] {
        let prior = history(key, days: 28).filter { $0 > 0 }
        if let current = value(key), current > 0, prior.count >= 3,
           let usual = PerformanceMath.median(prior) {
          let delta = current - usual
          parts.append(PerformanceMath.bounded(0.72 + direction * delta / (usual * scale) * 0.25))
          sources.append(name)
          if prior.count >= 7 { mature += 1 }
          details.append("\(key) · \(current.amount) \(unit) today, \(usual.amount) usual (\(prior.count) days).")
        } else if value(key) != nil {
          details.append("\(name) · \(prior.count)/3 earlier days for an initial comparison.")
        } else {
          details.append("\(name) · no reading for this day.")
        }
      }
      guard !parts.isEmpty else {
        return .init(details: details, basis: [hrv, "Resting heart rate", "Sleep duration"].contains { value($0) != nil } ? "Building baseline" : "Needs a reading")
      }
      let early = mature < 2
      let basis = sources.count == 1 ? sources[0] + " estimate" : early ? "Early estimate" : "Personal baseline"
      return .init(value: (100 * parts.reduce(0,+) / Double(parts.count)).rounded(),
                   details: details, basis: basis, provisional: early)
    case .strain:
      var load = value("Heart rate load") ?? 0
      let coverage = Int(value("Heart rate coverage") ?? 0)
      var details = [
        "\(coverage) minutes with measured heart rate",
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
          details.append("\(block.title) · \(uncovered.count) min at effort \(effort)/10")
        }
      }
      details += sessions.map { "\($0.name) · \(Int($0.minutes)) min" }
      if coverage > 0 || !counted.isEmpty {
        return .init(value: PerformanceMath.strain(load: load), details: details,
                     basis: coverage > 0 ? "Heart rate" : "Logged effort")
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

    }
  }
  func loadPulse(from start: Date, to end: Date) async -> (
    [String: [DailyReading]], [Date: Set<Int>], [Date: Set<Int>]
  ) {
    var loads = [Date: Double]()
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
      for (bin, bpm) in peak {
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: Double(bin) * 60))
        coverage[day, default: []].insert(bin)
        if bpm >= 0.80 * maxHR { elevated[day, default: []].insert(bin) }
        let fraction = PerformanceMath.bounded((bpm - 65) / max(1, maxHR - 65))
        loads[day, default: 0] += 3 * fraction * fraction
      }
      cursor = until
    }
    return (
      [
        "Heart rate load": loads.map { DailyReading(date: $0.key, value: $0.value) },
        "Heart rate coverage": coverage.map {
          DailyReading(date: $0.key, value: Double($0.value.count))
        },
      ], coverage, elevated
    )
  }
}

private extension PerformanceMetric {
  var symbol: String {
    switch self {
    case .sleep: "moon.stars"
    case .recovery: "waveform.path.ecg"
    case .strain: "bolt"
    }
  }
  var emptyLabel: String {
    switch self {
    case .sleep: "Needs sleep data"
    case .recovery: "Building baseline"
    case .strain: "Awaiting activity"
    }
  }
  func number(_ value: Double) -> String {
    self == .strain ? String(format: "%.1f", value) : value.whole
  }
}

struct ScoreRing: View {
  var metric: PerformanceMetric
  var value: Double?
  var body: some View {
    ZStack {
      Circle().strokeBorder(metric.tint.opacity(0.17), lineWidth: 6)
      if let value {
        Circle().inset(by: 3)
          .trim(from: 0, to: PerformanceMath.bounded(value / metric.limit))
          .stroke(metric.tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }
      VStack(spacing: 0) {
        if let value {
          Text(metric.number(value)).font(.system(.largeTitle, design: .serif).weight(.medium))
            .monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
          Text("/ " + String(Int(metric.limit))).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
        } else {
          Image(systemName: metric.symbol).font(.title).foregroundStyle(metric.tint)
        }
      }.padding(12)
    }.aspectRatio(1, contentMode: .fit)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(metric.rawValue)
      .accessibilityValue(value.map { metric.number($0) + " out of " + String(Int(metric.limit)) } ?? "No score")
  }
}

private struct ScoreSelection: Identifiable {
  let metric: PerformanceMetric
  let day: Date
  var id: PerformanceMetric { metric }
}

struct ScoreStrip: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var journal: Journal
  @State private var selected: ScoreSelection?
  var offersConnection = true

  // A historical reading carries its date through to the detail screen.
  private func tile(_ metric: PerformanceMetric) -> some View {
    let cal = Calendar.current
    let today = cal.startOfDay(for: .now)
    var day = today
    var reading = health.reading(metric, day: today, blocks: journal.sessions)
    if reading.value == nil, health.updated != nil {
      for offset in 1...7 {
        guard let prior = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
        let previous = health.reading(metric, day: prior, blocks: journal.sessions)
        if previous.value != nil { day = prior; reading = previous; break }
      }
    }
    let loading = health.loading && health.updated == nil
    let note: String
    if day != today {
      note = day.formatted(.dateTime.month(.abbreviated).day()) + " · Latest"
    } else if !reading.basis.isEmpty {
      note = reading.basis
    } else if reading.value != nil {
      note = metric == .sleep ? "Last night" : "Today"
    } else {
      note = loading ? "Loading" : health.requested ? metric.emptyLabel : "No reading"
    }
    let number = reading.value.map(metric.number)
    let layout = typeSize >= .xxLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
    return Button { selected = ScoreSelection(metric: metric, day: day) } label: {
      layout {
        Image(systemName: metric.symbol).font(.headline).foregroundStyle(metric.tint)
        VStack(alignment: .leading, spacing: 2) {
          Text(metric.rawValue).font(.subheadline.weight(.semibold))
          HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(number ?? "—").font(.system(.title2, design: .serif).weight(.medium)).monospacedDigit()
            if number != nil {
              Text("/\(Int(metric.limit))").font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
            }
          }
          Text(note).font(.caption).foregroundStyle(Ink.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(metric.rawValue)
      .accessibilityValue([number.map { $0 + " out of " + String(Int(metric.limit)) }, note].compactMap { $0 }.joined(separator: ", "))
      .accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("performance-" + metric.rawValue.lowercased())
  }

  var body: some View {
    let inRows = typeSize >= .xxLarge
    let layout = inRows ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
    VStack(alignment: .leading, spacing: 14) {
      Text("Daily performance").font(.headline).accessibilityAddTraits(.isHeader)
      Divider()
      layout {
        ForEach([PerformanceMetric.recovery, .strain, .sleep]) { metric in
          if metric != .recovery, inRows { Divider() }
          tile(metric)
        }
      }
      if offersConnection && !health.requested {
        Button("Connect Apple Health", systemImage: "heart.text.square") {
          Task { await health.connect() }
        }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
      }
    }.panel()
      .sheet(item: $selected) { ScoreDetail(metric: $0.metric, day: $0.day) }
  }
}
struct ScoreDetail: View {
  var metric: PerformanceMetric
  var day: Date
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var journal: Journal
  @Environment(\.dismiss) var dismiss
  @State private var range = 30
  var body: some View {
    let blocks = journal.sessions
    let reading = health.reading(metric, day: day, blocks: blocks)
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 20) {
            ScoreRing(metric: metric, value: reading.value).frame(width: 104)
            VStack(alignment: .leading, spacing: 6) {
              Kicker(day.formatted(date: .abbreviated, time: .omitted))
              Text(reading.basis.isEmpty ? (reading.value == nil ? metric.emptyLabel : metric.rawValue + " score") : reading.basis)
                .font(.title3.weight(.semibold))
              if !Calendar.current.isDateInToday(day) { Text("Latest available score · no score today").font(.caption).foregroundStyle(Ink.muted) }
            }
          }.padding(16).frame(maxWidth: .infinity, alignment: .leading).instrumentSurface(metric.tint)
          Text("LifeOS estimate · 0–\(Int(metric.limit))").font(.caption).foregroundStyle(
            .secondary)
          VStack(alignment: .leading, spacing: 12) {
            ForEach(reading.details, id: \.self) { Text($0).font(.subheadline) }
            if reading.value == nil || reading.provisional || !Calendar.current.isDateInToday(day) {
              Button("Review Health sharing", systemImage: "heart.text.square") {
                Task { await health.connect(metric == .strain ? .training : .recovery) }
              }.font(.subheadline.weight(.semibold))
            }
          }.panel()
          Picker("History", selection: $range) {
            ForEach([7, 30, 90, 365], id: \.self) { Text("\($0)d") }
          }.pickerStyle(.segmented)
          let points = (0..<range).compactMap { offset -> DailyReading? in
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now)!
            return health.reading(metric, day: date, blocks: blocks).value.map {
              DailyReading(date: date, value: $0)
            }
          }
          if points.isEmpty {
            Text("No scored days in this period.").font(.subheadline).foregroundStyle(Ink.muted)
          } else {
            DailyTrace(points: Array(points.reversed()), name: metric.rawValue, tint: metric.tint)
              .chartYScale(domain: 0...metric.limit).frame(height: 160)
          }
          Text("\(points.count) of \(range) days scored").font(.caption)
        }.pageStyle()
      }.navigationTitle(metric.rawValue).toolbar { Button("Done") { dismiss() } }
    }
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
          "VO₂ max \(last.value.amount) · \(last.date.formatted(date:.abbreviated,time:.omitted))")
        Chart(points) { p in
          PointMark(x: .value("Day", p.date), y: .value("VO₂ max", p.value)).foregroundStyle(.mint)
        }.frame(height: 78)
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
