import Charts
import HealthKit
import SwiftUI

struct DailyReading: Identifiable {
  var date: Date
  var value: Double
  var id: Date { date }
}
/// Connect adjacent recorded days only. A gap means no reading was shared.
struct DailyTrace: View {
  let points: [DailyReading]
  let name: String
  let tint: Color

  var body: some View {
    let first = points.first?.date ?? .now
    Chart(Array(points.enumerated()), id: \.element.date) { index, point in
      let elapsed = Calendar.current.dateComponents([.day], from: first, to: point.date).day ?? 0
      LineMark(x: .value("Day", point.date), y: .value(name, point.value),
               series: .value("Recorded period", elapsed - index))
        .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
      PointMark(x: .value("Day", point.date), y: .value(name, point.value))
        .foregroundStyle(tint).symbolSize(points.count > 40 ? 7 : 18)
    }
    .chartLegend(.hidden)
    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
    .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
      AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [2, 4])).foregroundStyle(Ink.line)
      AxisValueLabel()
    } }
  }
}
struct HealthMetric: Identifiable {
  let id: String
  let type: HKQuantityTypeIdentifier
  let unit: HKUnit
  let suffix: String
  var total = false
  static let all = [
    HealthMetric(
      id: "Resting heart rate", type: .restingHeartRate, unit: .count().unitDivided(by: .minute()),
      suffix: "bpm"),
    HealthMetric(
      id: "Heart rate variability", type: .heartRateVariabilitySDNN,
      unit: .secondUnit(with: .milli), suffix: "ms"),
    HealthMetric(
      id: "Breathing rate", type: .respiratoryRate, unit: .count().unitDivided(by: .minute()),
      suffix: "breaths/min"),
    HealthMetric(
      id: "Cardio fitness", type: .vo2Max, unit: HKUnit(from: "ml/kg*min"), suffix: "mL/kg/min"),
    HealthMetric(id: "Weight", type: .bodyMass, unit: .gramUnit(with: .kilo), suffix: "kg"),
    HealthMetric(id: "Body fat", type: .bodyFatPercentage, unit: .percent(), suffix: "%"),
    HealthMetric(id: "Steps", type: .stepCount, unit: .count(), suffix: "steps", total: true),
    HealthMetric(
      id: "Active energy", type: .activeEnergyBurned, unit: .kilocalorie(), suffix: "kcal",
      total: true),
    HealthMetric(
      id: "Exercise", type: .appleExerciseTime, unit: .minute(), suffix: "min", total: true),
    HealthMetric(
      id: "Dietary energy", type: .dietaryEnergyConsumed, unit: .kilocalorie(), suffix: "kcal",
      total: true),
    HealthMetric(
      id: "Dietary protein", type: .dietaryProtein, unit: .gram(), suffix: "g", total: true),
    HealthMetric(
      id: "Dietary carbs", type: .dietaryCarbohydrates, unit: .gram(), suffix: "g", total: true),
    HealthMetric(
      id: "Dietary fat", type: .dietaryFatTotal, unit: .gram(), suffix: "g", total: true),
  ]
  static let sleep = ["Sleep duration", "REM sleep", "Deep sleep", "Core sleep"]
  static var names: [String] { sleep + ["Overnight HRV"] + all.map(\.id) }
  static func periodName(for metric: String, count: Int) -> String {
    let period = sleep.contains(metric) || metric == "Overnight HRV" ? "night" : "day"
    return count == 1 ? period : period + "s"
  }
  static func unit(_ name: String, pounds: Bool = false) -> String {
    if sleep.contains(name) { return "h" }
    if name == "Weight" && pounds { return "lb" }
    if name == "Overnight HRV" { return "ms" }
    return all.first { $0.id == name }?.suffix ?? ""
  }

  static func chartValue(_ value: Double, for name: String, pounds: Bool = false) -> Double {
    if sleep.contains(name) { return value / 60 }
    if name == "Weight" && pounds {
      return Measurement(value: value, unit: UnitMass.kilograms).converted(to: .pounds).value
    }
    return value
  }

  static func formatted(_ value: Double, for name: String, pounds: Bool = false) -> String {
    if sleep.contains(name) || name == "Exercise" { return ActivityStore.duration(value) }
    let value = chartValue(value, for: name, pounds: pounds)
    if name == "Body fat" { return "\(value.amount)%" }
    let suffix = unit(name, pounds: pounds)
    let number = ["Steps", "Active energy", "Dietary energy"].contains(name) ? value.whole : value.amount
    return suffix.isEmpty ? number : "\(number) \(suffix)"
  }
}

extension ActivityStore {
  func loadTrends(from start: Date, to now: Date) async -> [String: [DailyReading]] {
    var result: [String: [DailyReading]] = [:]
    let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
    for metric in HealthMetric.all {
      if Task.isCancelled { return [:] }
      let type = HKQuantityType(metric.type)
      let query = HKStatisticsCollectionQueryDescriptor(
        predicate: .quantitySample(type: type, predicate: predicate),
        options: metric.total ? .cumulativeSum : .discreteAverage, anchorDate: start,
        intervalComponents: DateComponents(day: 1))
      guard let collection = try? await query.result(for: store) else { continue }
      var points: [DailyReading] = []
      collection.enumerateStatistics(from: start, to: now) { stat, _ in
        if let q = metric.total ? stat.sumQuantity() : stat.averageQuantity() {
          let value =
            q.doubleValue(for: metric.unit) * (metric.type == .bodyFatPercentage ? 100 : 1)
          points.append(DailyReading(date: stat.startDate, value: value))
        }
      }
      result[metric.id] = points
    }
    let sleep = HKSampleQueryDescriptor(
      predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: Calendar.current.date(byAdding:.day,value:-1,to:start), end:now))],
      sortDescriptors: [])
    var nights: [String: [Date: [DateInterval]]] = [:]
    let samples = (try? await sleep.result(for: store)) ?? []
    var awake = [Date:[DateInterval]](), staged = Set<Date>()
    for sample in samples {

      // Attribute sleep to the morning of the night ending at noon.
      let cal = Calendar.current
      let day = cal.component(.hour, from: sample.endDate) >= 18
        ? cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: sample.endDate)!)
        : cal.startOfDay(for: sample.endDate)
      guard day >= cal.startOfDay(for:start), day <= cal.startOfDay(for: now),
        let yesterday = cal.date(byAdding: .day, value: -1, to: day),
        let evening = cal.date(bySettingHour: 18, minute: 0, second: 0, of: yesterday),
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { continue }
      let left = max(evening, sample.startDate), right = min(noon, sample.endDate)
      guard left < right else { continue }
      let interval = DateInterval(start: left, end: right)
      if sample.value == HKCategoryValueSleepAnalysis.awake.rawValue { awake[day, default:[]].append(interval); continue }
      guard HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue).contains(sample.value) else { continue }
      nights["Sleep duration", default: [:]][day, default: []].append(interval)
      let stages = [
        HKCategoryValueSleepAnalysis.asleepREM.rawValue: "REM sleep",
        HKCategoryValueSleepAnalysis.asleepCore.rawValue: "Core sleep",
        HKCategoryValueSleepAnalysis.asleepDeep.rawValue: "Deep sleep",
      ]
      if let stage = stages[sample.value] {
        staged.insert(day)
        nights[stage, default: [:]][day, default: []].append(interval)
      }
    }
    let cal = Calendar.current
    let overnight = HKQuery.predicateForSamples(withStart:cal.date(byAdding:.day,value:-1,to:start),end:now)
    let hrvQuery = HKSampleQueryDescriptor(predicates:[.quantitySample(type:HKQuantityType(.heartRateVariabilitySDNN),predicate:overnight)],sortDescriptors:[])
    var hrvNights = [Date:[Double]]()
    for beat in (try? await hrvQuery.result(for:store)) ?? [] {
      let time = beat.startDate
      let day = cal.startOfDay(for:cal.component(.hour,from:time) >= 18 ? cal.date(byAdding:.day,value:1,to:time)! : time)
      guard nights["Sleep duration"]?[day]?.contains(where:{ $0.contains(time) }) == true else { continue }
      hrvNights[day,default:[]].append(beat.quantity.doubleValue(for:.secondUnit(with:.milli)))
    }
    result["Overnight HRV"] = hrvNights.compactMap { day,values in PerformanceMath.median(values).map { DailyReading(date:day,value:$0) } }
    for (day, periods) in nights["Sleep duration"] ?? [:] {
      guard let first = periods.map(\.start).min(), let last = periods.map(\.end).max() else { continue }
      let parts = Calendar.current.dateComponents([.hour,.minute],from:first)
      let onset = ((parts.hour ?? 0) * 60 + (parts.minute ?? 0) + 720) % 1440
      result["Sleep onset",default:[]].append(DailyReading(date:day,value:Double(onset)))
      if staged.contains(day) {
        let gaps = (awake[day] ?? []).compactMap { $0.intersection(with:DateInterval(start:first,end:last)) }.sorted { $0.start < $1.start }
        var merged = [DateInterval]()
        for gap in gaps where gap.duration > 0 {
          if let end = merged.last?.end, gap.start <= end { merged[merged.count-1].end = max(end,gap.end) } else { merged.append(gap) }
        }
        result["Awake minutes",default:[]].append(DailyReading(date:day,value:merged.reduce(0){$0+$1.duration}/60))
        result["Awakenings",default:[]].append(DailyReading(date:day,value:Double(merged.count)))
      }
    }
    for (name, days) in nights {
      result[name] = days.compactMap { date, intervals in
        Self.sleepDuration(intervals).map { DailyReading(date: date, value: $0) }
      }.sorted { $0.date < $1.date }
    }
    return result
  }
  static func comparison(_ name: String, rows: [DailyReading], pounds: Bool = false) -> String? {
    guard let latest = rows.last else { return nil }
    let prior = rows.dropLast().filter {
      $0.date >= Calendar.current.date(byAdding: .day, value: -28, to: latest.date)!
    }
    guard prior.count >= 7 else { return nil }
    let avg = prior.map(\.value).reduce(0, +) / Double(prior.count)
    let delta = latest.value - avg
    let unit = name == "Body fat" ? "\(abs(delta).amount) percentage points" : HealthMetric.formatted(abs(delta), for: name, pounds: pounds)
    let baseline = "the average of the previous \(prior.count) recorded \(HealthMetric.periodName(for: name, count: prior.count))"
    if HealthMetric.formatted(latest.value, for: name, pounds: pounds) == HealthMetric.formatted(avg, for: name, pounds: pounds) {
      return "Matches \(baseline)."
    }
    return "\(unit) \(delta > 0 ? "above" : "below") \(baseline)."
  }
  var restingDelta: Double? {
    guard let rows = trends["Resting heart rate"], let last = rows.last,
      Calendar.current.isDateInToday(last.date)
    else { return nil }
    let cutoff = Calendar.current.date(byAdding: .day, value: -28, to: last.date)!
    let baseline = rows.dropLast().filter { $0.date >= cutoff }
    guard baseline.count >= 7 else { return nil }
    return last.value - baseline.map(\.value).reduce(0, +) / Double(baseline.count)
  }
  var sleepConsistency: String? {
    let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date.now)!
    let values = (trends["Sleep duration"] ?? []).filter { $0.date >= cutoff }.map(\.value)
    guard values.count >= 3 else { return nil }
    let mean = values.reduce(0, +) / Double(values.count)
    let spread = sqrt(values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(values.count))
    return
      "Sleep duration varied by about \(Self.duration(spread)) across \(values.count) recorded nights this week (standard deviation)."
  }
}

struct TrendsView: View {
  @EnvironmentObject var health: ActivityStore
  @EnvironmentObject var journal: Journal
  @AppStorage("SavorWeightUnit") private var pounds = false
  private func readings() -> [DailyReading] {
    let shared = health.trends[metric] ?? []
    var values = Dictionary(shared.map { ($0.date,$0.value) },uniquingKeysWith:{ _,new in new })
    let cal = Calendar.current
    if metric == "Weight" {
      for w in journal.data.weights.sorted(by:{ $0.date < $1.date }) { values[cal.startOfDay(for:w.date)] = w.kg }
    } else if metric.hasPrefix("Dietary ") {
      for (day, entries) in Dictionary(grouping:journal.data.entries,by:{cal.startOfDay(for:$0.date)}) where values[day] == nil {
        if metric == "Dietary energy", !entries.contains(where:\.unknownEnergy) { values[day] = entries.reduce(0){$0+$1.energy} }
        let fields: [String:KeyPath<Food,Double?>] = ["Dietary protein":\.protein,"Dietary carbs":\.carbs,"Dietary fat":\.fat]
        if let field = fields[metric] {
          let grams = entries.compactMap { $0.nutrient(field) }
          if grams.count == entries.count { values[day] = grams.reduce(0,+) }
        }
      }
    }
    return values.map { DailyReading(date:$0.key,value:$0.value) }.sorted { $0.date < $1.date }
  }
  @State private var metric = "Sleep duration"
  @State private var days = 30

  var body: some View {
    let cutoff = Calendar.current.date(
      byAdding: .day, value: 1 - days, to: Calendar.current.startOfDay(for: .now))!
    let history = readings().filter { $0.date <= .now }
    let points = history.filter { $0.date >= cutoff }
    VStack(alignment: .leading, spacing: 14) {
      Text("Health trends").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading, spacing: 14) {
        Picker("Measurement", selection: $metric) {
          ForEach(HealthMetric.names, id: \.self) { Text($0) }
        }.pickerStyle(.menu)
        if metric.hasPrefix("Dietary ") {
          Text("Apple Health takes priority. Complete journal totals fill days without a Health reading.")
            .font(.caption).foregroundStyle(Ink.muted)
        }
        if let last = points.last {
          Text(HealthMetric.formatted(last.value, for: metric, pounds: pounds))
            .font(.system(.largeTitle, design: .serif).weight(.medium)).monospacedDigit()
          let unit = HealthMetric.unit(metric, pounds: pounds)
          let plotted = points.map { DailyReading(date: $0.date, value: HealthMetric.chartValue($0.value, for: metric, pounds: pounds)) }
          DailyTrace(points: plotted, name: "\(metric) (\(unit))", tint: Ink.signal)
            .chartYAxisLabel(HealthMetric.sleep.contains(metric) ? "Hours" : unit)
            .chartXScale(domain: cutoff...Date.now).frame(height: 140)
          Text("\(points.count) \(HealthMetric.periodName(for: metric, count: points.count)) recorded · Latest \(last.date.formatted(date: .abbreviated, time: .omitted))")
            .font(.caption).foregroundStyle(Ink.muted)
          if let detail = ActivityStore.comparison(metric, rows: history, pounds: pounds) { Text(detail).font(.footnote) }
        } else {
          Text("No \(metric.lowercased()) readings in the last \(days) days.")
            .font(.subheadline).foregroundStyle(Ink.muted)
        }
        PillSegmentedBar(title: "Trend range", options: [7, 30, 90, 365].map { ("\($0) days", $0) }, selection: $days)
      }.panel()
    }
  }

}

struct HealthSharingAccess: View {
  @EnvironmentObject private var health: ActivityStore
  @State private var group = ActivityStore.AccessGroup.wellness

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Apple Health", systemImage: "heart.text.square")
        .font(.headline).accessibilityAddTraits(.isHeader)
      if !health.requested {
        Text("Choose which measurements to use for scores and trends.")
          .font(.subheadline).foregroundStyle(Ink.muted)
      }
      Picker("Share measurements", selection: $group) {
        ForEach(ActivityStore.AccessGroup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.menu)
      Button(health.requested ? "Manage Health access" : "Choose what to share") {
        Task { await health.connect(group) }
      }.buttonStyle(SolidButton())
      if let message = health.message {
        Text(message).font(.caption).foregroundStyle(Ink.muted)
      }
    }.panel()
  }
}
