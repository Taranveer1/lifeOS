import SwiftUI
import Charts

/// Personal comparisons, recomputed on device. No score is persisted or fed back into the plan.
struct StrainDay: Identifiable {
    let id: Date
    let reading: PerformanceReading
    let recovery: PerformanceReading
    let history: [Double]

    var target: ClosedRange<Int>? {
        guard history.count >= 5, let typical = PerformanceMath.median(history),
              let score = recovery.value else { return nil }
        // Keep the adjustment small until multiple recovery signals have a baseline.
        let adjustment = min(12, max(-12, (score - 72) * 0.35)) * (recovery.provisional ? 0.5 : 1)
        let center = Int((typical + adjustment).rounded())
        return max(0, center - 10)...min(100, center + 10)
    }

    var isInRange: Bool {
        guard let target, let value = reading.value else { return false }
        return target.contains(Int(value.rounded()))
    }

    var status: String {
        guard let target else {
            return history.count < 5 ? "Building baseline" : "Needs recovery"
        }
        guard let value = reading.value else { return "Awaiting activity" }
        let score = Int(value.rounded())
        if score < target.lowerBound { return "Below range" }
        if score > target.upperBound { return "Above range" }
        return "In range"
    }
}

extension ActivityStore {
    func strainHistory(ending: Date, days: Int, blocks: [PlanBlock]) -> [StrainDay] {
        let cal = Calendar.current
        let end = cal.startOfDay(for: ending)
        let grouped = Dictionary(grouping: blocks) { cal.startOfDay(for: $0.start) }
        let dates = (0..<(days + 14)).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: end) }
        let readings = dates.map { reading(.strain, day: $0, blocks: grouped[$0] ?? []) }
        return dates.indices.dropFirst(14).map { i in
            let prior = ((i - 14)..<i).compactMap { j -> Double? in
                let sample = readings[j]
                guard !sample.provisional, sample.includesEffort ||
                        (dailyIndex["Heart rate coverage"]?[dates[j]] ?? 0) >= 30 else { return nil }
                return sample.value
            }
            return StrainDay(id: dates[i], reading: readings[i],
                             recovery: reading(.recovery, day: dates[i], blocks: []), history: prior)
        }
    }
}

/// Measured minute peaks are shared by the workout trace, zones and cardio comparison.
struct WorkoutPulse {
    struct Sample: Identifiable {
        let id: Int
        let bpm: Double
        let zone: Int
        var time: Date { Date(timeIntervalSince1970: Double(id * 60)) }
        var units: Double { Double(zone + 1) }
    }
    let samples: [Sample]
    let reference: Int
    var zones: [Int] { (0..<5).map { n in samples.filter { $0.zone == n }.count } }
    var units: Int { Int(samples.reduce(0) { $0 + $1.units }) }
    static func zone(_ bpm: Double, maxHR: Int) -> Int {
        [60, 70, 80, 90].filter { bpm * 100 >= Double($0 * maxHR) }.count
    }
    init(workouts: [ActivitySession], peaks: [Int: Double], maxHR: Int, interval: DateInterval? = nil) {
        reference = maxHR
        var bins = Set<Int>()
        for workout in workouts where workout.minutes.isFinite && workout.minutes > 0 {
            let start = max(workout.date, interval?.start ?? workout.date)
            let end = min(workout.endDate ?? workout.date.addingTimeInterval(workout.minutes * 60),
                          interval?.end ?? .distantFuture)
            guard start < end, end.timeIntervalSince(start) <= 7 * 86400 else { continue }
            let first = Int(floor(start.timeIntervalSince1970 / 60))
            let stop = Int(ceil(end.timeIntervalSince1970 / 60))
            for minute in first..<stop where peaks[minute] != nil { bins.insert(minute) }
        }
        samples = bins.sorted().compactMap { bin in
            guard let bpm = peaks[bin], bpm.isFinite, bpm > 0 else { return nil }
            return Sample(id: bin, bpm: bpm, zone: Self.zone(bpm, maxHR: maxHR))
        }
    }
}

struct CardioComparison {
    struct Week: Identifiable {
        let id: Date
        let pulse: WorkoutPulse
        var label: String { id.formatted(.dateTime.month(.defaultDigits).day()) }
        var range: String {
            let end = Calendar.current.date(byAdding: .day, value: 6, to: id)!
            return (id..<end).formatted(.interval.day().month(.abbreviated))
        }
    }
    let weeks: [Week]
    let days: Int
    var recent: Int { weeks.last?.pulse.units ?? 0 }
    var average: Double { Double(weeks.reduce(0) { $0 + $1.pulse.units }) / 6 }
    var change: Int? { comparison(for: recent) }
    func comparison(for points: Int) -> Int? {
        guard days >= 10, weeks.first?.pulse.units ?? 0 > 0, recent > 0, points > 0, average > 0 else { return nil }
        return Int(((Double(points) / average - 1) * 100).rounded())
    }
    init(ending: Date, workouts: [ActivitySession], peaks: [Int: Double], maxHR: Int) {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: ending))!
        let cutoff = cal.date(byAdding: .day, value: -42, to: tomorrow)!
        let cardio = workouts.filter {
            ["Swim", "Cycling", "Run", "Walk", "Hike", "Rowing", "Interval training"].contains($0.name)
                && $0.date < tomorrow && ($0.endDate ?? $0.date.addingTimeInterval($0.minutes * 60)) > cutoff
        }
        weeks = (1...6).reversed().map { n in
            let start = cal.date(byAdding: .day, value: -7 * n, to: tomorrow)!
            let interval = DateInterval(start: start, end: cal.date(byAdding: .day, value: 7, to: start)!)
            return Week(id: start, pulse: WorkoutPulse(workouts: cardio, peaks: peaks, maxHR: maxHR, interval: interval))
        }
        days = Set(weeks.flatMap { $0.pulse.samples }.map { cal.startOfDay(for: $0.time) }).count
    }
}

extension PerformanceMetric {
    var light: Color {
        switch self {
        case .strain: Color(red: 0.39, green: 0.80, blue: 1)
        case .recovery: Color(red: 0.38, green: 0.91, blue: 0.68)
        case .sleep: Color(red: 0.79, green: 0.68, blue: 1)
        case .stress: Color(red: 1, green: 0.74, blue: 0.47)
        }
    }
    var glyph: String {
        switch self {
        case .strain: "bolt.fill"
        case .recovery: "heart.fill"
        case .sleep: "moon.fill"
        case .stress: "waveform.path.ecg"
        }
    }
}

extension View {
    func trainingSurface(padding: CGFloat = 18) -> some View {
        self.padding(padding)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.11, green: 0.17, blue: 0.25), Color(red: 0.065, green: 0.085, blue: 0.135)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [PerformanceMetric.strain.light.opacity(0.13), .clear], center: .topLeading, startRadius: 0, endRadius: 210)
                RadialGradient(colors: [PerformanceMetric.sleep.light.opacity(0.13), .clear], center: .topTrailing, startRadius: 0, endRadius: 210)
            }.clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous).strokeBorder(.white.opacity(0.09)))
        .shadow(color: Color.black.opacity(0.09), radius: 9, y: 4)
    }
}

struct PerformanceRing: View {
    let metric: PerformanceMetric
    let value: Double?
    var iconOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(metric.light.opacity(0.16), lineWidth: 7)
            if let value, value > 0 {
                Circle().trim(from: 0, to: min(1, value / 100))
                    .stroke(metric.light, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 2) {
                Image(systemName: metric.glyph).font(iconOnly || value == nil ? .title3 : .caption2).foregroundStyle(metric.light)
                if !iconOnly {
                    Text(value.map { $0.whole + "%" } ?? "—").font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
                }
            }.padding(5).dynamicTypeSize(...DynamicTypeSize.xLarge)
        }.padding(4).aspectRatio(1, contentMode: .fit)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: value)
            .accessibilityElement(children: .ignore).accessibilityLabel(metric.rawValue)
            .accessibilityValue(value.map { $0.whole + "%" } ?? "No score")
    }
}

struct PerformancePanel: View {
    @EnvironmentObject private var health: ActivityStore
    @EnvironmentObject private var journal: Journal
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: PerformanceMetric?
    var day: Date
    var offersConnection = true

    var body: some View {
        let blocks = journal.data.blocks ?? []
        let date = Calendar.current.startOfDay(for: day)
        let strain = health.strainHistory(ending: date, days: 1, blocks: blocks).first!
        let sleep = health.reading(.sleep, day: date, blocks: [])
        let stress = health.reading(.stress, day: date, blocks: [])
        let duration = health.dailyIndex["Sleep duration"]?[date]
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(Calendar.current.isDateInToday(date) ? "Daily performance" : date.formatted(.dateTime.weekday(.wide).month().day()))
                    .font(.system(.headline, design: .rounded).weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if health.loading {
                    ProgressView().controlSize(.small).tint(.white).accessibilityLabel("Updating activity")
                } else if let updated = health.updated, Calendar.current.isDateInToday(date), !size.isAccessibilitySize {
                    Label(updated.formatted(date: Calendar.current.isDateInToday(updated) ? .omitted : .abbreviated, time: .shortened), systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.78))
                        .accessibilityLabel("Health updated " + updated.formatted())
                }
            }
            layout {
                gauge(.strain, strain.reading)
                gauge(.recovery, strain.recovery)
                gauge(.sleep, sleep, duration: duration)
            }
            Button { selected = .strain } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                        row {
                            Text("Target strain").font(.subheadline.weight(.semibold))
                            if let target = strain.target {
                                Text("\(target.lowerBound)–\(target.upperBound)%").font(.subheadline.bold()).foregroundStyle(PerformanceMetric.strain.light)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.white.opacity(0.72))
                    }
                    if let range = strain.target {
                        GeometryReader { proxy in
                            let w = max(0, proxy.size.width - 14)
                            Capsule().fill(.white.opacity(0.14)).frame(width: w).offset(x: 7)
                            Capsule().fill(PerformanceMetric.strain.light.opacity(0.75))
                                .frame(width: w * CGFloat(range.upperBound - range.lowerBound) / 100)
                                .offset(x: 7 + w * CGFloat(range.lowerBound) / 100)
                            if let value = strain.reading.value {
                                Circle().fill(.white).frame(width: 14, height: 14)
                                    .overlay(Circle().stroke(.black.opacity(0.12)))
                                    .shadow(radius: 3).offset(x: w * value / 100, y: -3)
                            }
                        }.frame(height: 8).accessibilityHidden(true)
                        Text(strain.status + (strain.recovery.provisional ? " · Early recovery estimate" : " · Based on your last 14 days"))
                            .font(.caption).foregroundStyle(.white.opacity(0.8))
                    } else {
                        if strain.history.count < 5 {
                            HStack(spacing: 4) {
                                ForEach(0..<5, id: \.self) { n in
                                    Capsule().fill(n < strain.history.count ? PerformanceMetric.strain.light : .white.opacity(0.17))
                                }
                            }.frame(height: 4).accessibilityHidden(true)
                            Text("\(strain.history.count) of 5 days recorded to estimate your range")
                                .font(.caption).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("A recovery score is needed for this day.").font(.caption).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("training-target")
            Divider().overlay(.white.opacity(0.24)).padding(.bottom, -9)
            Button { selected = .stress } label: {
                HStack {
                    Image(systemName: PerformanceMetric.stress.glyph).foregroundStyle(PerformanceMetric.stress.light)
                    let stressLayout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
                    stressLayout {
                        Text("Stress").font(.subheadline.weight(.semibold))
                        if !size.isAccessibilitySize { Spacer() }
                        Text(stress.value.map { "\($0.whole)% · Estimate" } ?? "No reading")
                            .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("performance-stress")
            if offersConnection && !health.requested {
                Button { Task { await health.connect() } } label: {
                    Label("Connect Apple Health", systemImage: "heart.text.square")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.13), in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .monospacedDigit().foregroundStyle(.white).padding(18)
        .padding(.bottom, offersConnection && !health.requested ? 0 : -9)
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
        .trainingSurface(padding: 0)
        .sheet(item: $selected) { ScoreDetail(metric: $0, day: date) }
    }

    private func gauge(_ metric: PerformanceMetric, _ reading: PerformanceReading, duration: Double? = nil) -> some View {
        let large = size >= .xxLarge
        let layout = large ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 9))
        let score = reading.value.map { $0.whole + "%" } ?? "—"
        let note = duration.map { ActivityStore.duration($0) } ?? (reading.provisional ? "Estimate" : reading.includesEffort ? "Effort" : nil)
        return Button { selected = metric } label: {
            layout {
                PerformanceRing(metric: metric, value: reading.value, iconOnly: large)
                    .frame(maxWidth: large ? 58 : 105)
                    .accessibilityHidden(true)
                VStack(alignment: large ? .leading : .center, spacing: 3) {
                    Text(metric.rawValue).font(.subheadline.weight(.semibold)).lineLimit(large ? nil : 1).minimumScaleFactor(0.78)
                    if large { Text(score).font(.headline) }
                    if let note {
                        Text(note).font(.caption2).foregroundStyle(.white.opacity(0.78)).lineLimit(large ? nil : 1).minimumScaleFactor(0.75)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: large ? .leading : .center)
        }.buttonStyle(.plain)
            .accessibilityLabel(metric.rawValue)
            .accessibilityValue([reading.value == nil ? "No score" : score, note].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("performance-" + metric.rawValue.lowercased())
    }
}

struct StrainHistory: View {
    let ending: Date
    @EnvironmentObject private var health: ActivityStore
    @EnvironmentObject private var journal: Journal

    var body: some View {
        let days = health.strainHistory(ending: ending, days: 14, blocks: journal.data.blocks ?? [])
        let scored = days.filter { $0.target != nil && $0.reading.value != nil }
        VStack(alignment: .leading, spacing: 12) {
            Text("Target strain").font(.headline)
            if let last = days.last, let range = last.target {
                Text("\(range.lowerBound)–\(range.upperBound)% · \(last.status)").font(.title3.bold()).monospacedDigit()
                if last.recovery.provisional { Text("Based on an early recovery estimate.").font(.caption) }
            } else {
                Text("Building your range").font(.title3.bold())
                Text("This needs a recovery score and five of the previous 14 days with at least 30 minutes of pulse readings or recorded effort.")
                    .font(.subheadline).foregroundStyle(Ink.muted)
            }
            if days.contains(where: { $0.reading.value != nil || $0.target != nil }) {
                Chart(days) { day in
                    if let target = day.target {
                        BarMark(x: .value("Date", day.id, unit: .day), yStart: .value("Low", target.lowerBound),
                                yEnd: .value("High", target.upperBound), width: .ratio(0.8))
                            .foregroundStyle(Ink.citrus.opacity(0.28)).cornerRadius(4)
                    }
                    if let value = day.reading.value {
                        PointMark(x: .value("Date", day.id, unit: .day), y: .value("Strain", value))
                            .foregroundStyle(Ink.citrus).symbolSize(28)
                    }
                }.chartYScale(domain: 0...100).chartYAxis {
                    AxisMarks(values: [0, 50, 100])
                }.frame(height: 140)
                Text("Dots show strain. Bars show the target range.").font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                if !scored.isEmpty {
                    LabeledContent("Days in range", value: "\(scored.filter(\.isInRange).count) of \(scored.count) compared")
                        .font(.subheadline.weight(.medium))
                }
            }
            DisclosureGroup("How it works") {
                Text("LifeOS uses the median of qualifying days, adjusted by 0.35 points for each recovery point above or below 72, up to 12 points. Early estimates halve the adjustment. The band extends 10 points on each side. The range describes recent activity. Rest days can fall below it.")
                    .font(.footnote).foregroundStyle(Ink.muted).padding(.top, 6)
            }.font(.subheadline)
        }.panel()
    }
}

struct CardioLoadCard: View {
    @EnvironmentObject private var health: ActivityStore
    @AppStorage("training.maxHR") private var maxHR = 185
    let day: Date
    @State private var expanded = false
    @State private var selection: Date?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let stats = CardioComparison(ending: day, workouts: health.workouts, peaks: health.minutePeaks, maxHR: maxHR)
        let chosen = stats.weeks.first { $0.id == selection } ?? stats.weeks[5]
        let amount = chosen.pulse.units
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Cardio load", systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                if !size.isAccessibilitySize { Text("6 weeks").font(.caption).foregroundStyle(Ink.muted) }
            }
            if stats.days > 0 {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
                layout {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(amount == 0 ? "—" : amount.formatted()).font(.system(.largeTitle, design: .rounded).bold())
                        Text("pts").font(.subheadline).foregroundStyle(Ink.muted)
                    }
                    if let change = stats.comparison(for: amount) {
                        Text(change == 0 ? "On average" : String(format: "%+d%%", change))
                            .font(.caption.weight(.bold)).foregroundStyle(Ink.citrus)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Ink.citrus.opacity(0.1), in: Capsule())
                            .accessibilityLabel("\(change) percent from weekly average")
                    }
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(chosen.range).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
                }.monospacedDigit().accessibilityElement(children: .combine)
                LoadBars(stats: stats, selected: chosen.id) { selection = $0 }
                if stats.change != nil {
                    Text("Six-week average · \(stats.average.whole) pts")
                        .font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                if !chosen.pulse.samples.isEmpty {
                    ZoneDistribution(pulse: chosen.pulse)
                } else {
                    Text("No workout heart rate readings this week.").font(.subheadline).foregroundStyle(Ink.muted)
                }
            }
            if stats.change == nil {
                let needsHistory = stats.days < 10
                if stats.days == 0 {
                    Text("Record a cardio workout with heart rate to see your weekly load and zones.")
                        .font(.subheadline).foregroundStyle(Ink.muted)
                } else if needsHistory {
                    Text("\(stats.days) of 10 cardio days recorded for comparison.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                } else {
                    Text("Comparison needs readings in both the first and most recent week.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }
            }
            DisclosureGroup("What counts", isExpanded: $expanded) {
                Text("Each minute of recorded cardio with heart rate adds 1–5 points according to its peak zone. Overlapping minutes count once. Gaps and workouts without pulse readings add no points. The comparison uses six consecutive seven-day periods, including the selected day.")
                    .font(.footnote).foregroundStyle(Ink.muted).padding(.top, 6)
            }.font(.subheadline)
        }.fixedSize(horizontal: false, vertical: true).panel()
            .onChange(of: day) { _, _ in selection = nil }
            .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Full-width tap targets keep even a zero-coverage week reachable.
private struct LoadBars: View {
    let stats: CardioComparison
    let selected: Date
    let select: (Date) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let high = max(1, stats.weeks.map { $0.pulse.units }.max() ?? 0)
        let height = 90.0
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(stats.weeks) { week in
                let active = week.id == selected
                let amount = week.pulse.units
                Button { select(week.id) } label: {
                    VStack(spacing: 6) {
                        Text(amount > 0 ? amount.formatted() : "—")
                            .font(.caption2.weight(active ? .bold : .medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.72)
                        GeometryReader { proxy in
                            let h = max(3, height * Double(amount) / Double(high))
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill((active ? Ink.citrus : Ink.citrus.opacity(0.28)).gradient)
                                .frame(width: proxy.size.width * 0.6, height: h)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }.frame(height: height)
                        Text(week.label).font(.caption.weight(active ? .bold : .regular))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                            .padding(.vertical, 4).frame(maxWidth: .infinity)
                            .background(active ? Ink.citrus.opacity(0.12) : .clear, in: Capsule())
                    }.foregroundStyle(active ? Ink.citrus : Ink.muted)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(week.range)
                    .accessibilityValue(amount > 0 ? "\(amount) points" : "No readings")
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
    }
}

struct ZoneDistribution: View {
    let pulse: WorkoutPulse
    @Environment(\.dynamicTypeSize) private var size
    private let colors: [Color] = [.cyan, .blue, .green, .orange, .pink]
    var body: some View {
        let zones = pulse.zones
        let thresholds = [60, 70, 80, 90].map { Int(ceil(Double($0 * pulse.reference) / 100)) }
        let bounds = ["<\(thresholds[0])", "\(thresholds[0])–\(thresholds[1]-1)",
                      "\(thresholds[1])–\(thresholds[2]-1)", "\(thresholds[2])–\(thresholds[3]-1)", "≥\(thresholds[3])"]
        VStack(alignment: .leading, spacing: 10) {
            Text("Heart rate zones").font(.headline)
            Text("\(ActivityStore.duration(Double(pulse.samples.count))) sampled · \(pulse.reference) bpm reference max")
                .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            ForEach((0..<5).reversed(), id: \.self) { n in
                let minutes = zones[n]
                let fraction = Double(minutes) / Double(max(1, pulse.samples.count))
                let label = HStack(spacing: 7) {
                    Text("Z\(n+1)").fontWeight(.semibold)
                    Text(bounds[n]).foregroundStyle(Ink.muted).frame(minWidth: 56, alignment: .leading)
                }
                let bar = GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Ink.raised)
                        Capsule().fill(colors[n].gradient).frame(width: geo.size.width * fraction)
                    }
                }.frame(height: 7)
                let time = Text(ActivityStore.duration(Double(minutes))).frame(minWidth: 52, alignment: .trailing)
                Group {
                    if size >= .xxLarge {
                        VStack(spacing: 6) {
                            HStack { label; Spacer(); time }
                            bar
                        }
                    } else {
                        HStack(spacing: 7) { label; bar; time }
                    }
                }.font(.caption.monospacedDigit()).accessibilityElement(children: .ignore)
                    .accessibilityLabel("Zone \(n+1), \(bounds[n]) beats per minute")
                    .accessibilityValue("\(minutes) minutes, \(fraction.formatted(.percent.precision(.fractionLength(0))))")
            }
        }
    }
}

struct WorkoutTrace: View {
    @EnvironmentObject private var health: ActivityStore
    @AppStorage("training.maxHR") private var maxHR = 185
    let workout: ActivitySession

    var body: some View {
        let pulse = WorkoutPulse(workouts: [workout], peaks: health.minutePeaks, maxHR: maxHR)
        if !pulse.samples.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Heart rate").font(.headline)
                    Spacer()
                    Text("\((pulse.samples.map(\.bpm).max() ?? 0).whole) bpm peak").font(.subheadline.monospacedDigit())
                }
                Chart(pulse.samples) { sample in
                    BarMark(x: .value("Time", sample.time, unit: .minute), y: .value("Peak bpm", sample.bpm))
                        .foregroundStyle(LinearGradient(colors: [.pink, .orange.opacity(0.4)], startPoint: .top, endPoint: .bottom))
                }.frame(height: 145)
                ZoneDistribution(pulse: pulse)
                Text("Each bar shows one minute’s peak. Gaps have no readings.").font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }.panel()
        } else {
            Label("Minute-by-minute heart rate is unavailable for this workout.", systemImage: "heart.slash")
                .font(.footnote).foregroundStyle(Ink.muted).panel()
        }
    }
}

struct TrainingDates: View {
    @Binding var offset: Int
    let now: Date
    var activeDays: Set<Date> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection
    var body: some View {
        HStack(spacing: 2) {
            ForEach(-6...0, id: \.self) { n in
                let day = Calendar.current.date(byAdding: .day, value: n, to: now)!
                let active = activeDays.contains(Calendar.current.startOfDay(for: day))
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { offset = n }
                } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.medium))
                        Text(day.formatted(.dateTime.day())).font(.system(.body, design: .rounded).weight(.bold))
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .frame(maxWidth: .infinity, minHeight: 53)
                    .foregroundStyle(offset == n ? Ink.paper : Ink.text)
                    .background {
                        if offset == n { Capsule().fill(Ink.text).matchedGeometryEffect(id: "day", in: selection) }
                    }
                    .overlay(alignment: .bottom) {
                        Circle().fill(offset == n ? Ink.paper : Ink.citrus).frame(width: 4, height: 4).opacity(active ? 1 : 0).offset(y: -3)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(n == 0 ? "Today" : day.formatted(date: .complete, time: .omitted))
                    .accessibilityValue(active ? "Workout" : "")
                    .accessibilityIdentifier("training-day-\(-n)")
                    .accessibilityAddTraits(offset == n ? .isSelected : [])
            }
        }.sensoryFeedback(.selection, trigger: offset)
    }
}

struct TrainingFuelCard: View {
    @EnvironmentObject private var journal: Journal
    let day: Date
    let open: () -> Void
    var body: some View {
        let entries = journal.entries(on: day)
        let energy = LoggedEnergy(entries)
        let goal = journal.data.goal(on: day)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Fueling", systemImage: "fork.knife").font(.headline)
                Spacer()
                if Calendar.current.isDateInToday(day) {
                    Button("Review goals", action: open).font(.subheadline.weight(.medium))
                }
            }
            if entries.isEmpty {
                Text("No meals logged in Food.").font(.subheadline).foregroundStyle(Ink.muted)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(energy.calories?.whole ?? "—").font(.system(.title, design: .rounded).bold())
                    Text(energy.isPartial ? "known kcal · partial" : goal.map { "of \($0) kcal" } ?? "kcal logged")
                        .font(.subheadline).foregroundStyle(Ink.muted)
                }
                MacroStrip(entries: entries, goals: journal.data.macroGoals)
            }
            if journal.data.reviewFuelTargets == true && Calendar.current.isDateInToday(day) {
                Text("Training changed since you set these goals.").font(.footnote).foregroundStyle(Ink.amber)
            }
        }.panel()
    }
}

struct WorkoutLogSheet: View {
    @EnvironmentObject private var journal: Journal
    @EnvironmentObject private var health: ActivityStore
    @Environment(\.dismiss) private var dismiss
    let recorded: ActivitySession?
    @State private var sport = Sport.run
    @State private var minutes = 30
    @State private var end = Date.now
    @State private var effort = 0
    @State private var note = ""
    @State private var lifts: [Lift] = []
    @State private var error: String?

    init(recorded: ActivitySession? = nil, dayOffset: Int = 0) {
        self.recorded = recorded
        if dayOffset < 0, let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: Date.now) {
            _end = State(initialValue: Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day)
        }
        if let recorded, let kind = recorded.sport {
            _sport = State(initialValue: kind)
            _minutes = State(initialValue: max(1, Int(recorded.minutes.rounded())))
            _end = State(initialValue: recorded.endDate ?? recorded.date.addingTimeInterval(recorded.minutes * 60))
        }
    }

    var body: some View {
        let start = recorded?.date ?? end.addingTimeInterval(-Double(minutes * 60))
        let matching = health.workouts.first {
            recorded == nil && $0.sport == sport && $0.date < end && ($0.endDate ?? $0.date.addingTimeInterval($0.minutes * 60)) > start
        }
        let overlapping = journal.sessions.first {
            if let recorded, $0.workoutID == recorded.id { return true }
            return $0.completed && $0.sport == sport && $0.start < end && $0.start.addingTimeInterval(Double(($0.actualMinutes ?? $0.minutes) * 60)) > start
        }
        NavigationStack {
            Form {
                Section("Activity") {
                    if let recorded {
                        Label(recorded.name, systemImage: sport.symbol)
                        Text(recorded.date.formatted() + " · " + ActivityStore.duration(recorded.minutes))
                    } else {
                        Picker("Workout", selection: $sport) {
                            ForEach([Sport.run, .bike, .swim, .strength]) { sport in
                                Label(sport.rawValue, systemImage: sport.symbol).tag(sport)
                            }
                        }.accessibilityIdentifier("workout-type")
                        DatePicker("Finished", selection: $end, in: ...Date.now)
                        VStack(alignment: .leading, spacing: 8) {
                            Stepper("Duration · \(ActivityStore.duration(Double(minutes)))", value: $minutes, in: 1...720)
                            HStack(spacing: 6) {
                                ForEach([15, 30, 45, 60], id: \.self) { option in
                                    Button {
                                        minutes = option
                                    } label: {
                                        Text(ActivityStore.duration(Double(option))).font(.footnote.weight(.semibold))
                                            .frame(maxWidth: .infinity, minHeight: 40)
                                            .foregroundStyle(minutes == option ? Ink.paper : Ink.text)
                                            .background(minutes == option ? Ink.text : Ink.raised, in: Capsule())
                                    }.buttonStyle(.plain).accessibilityAddTraits(minutes == option ? .isSelected : [])
                                }
                            }.dynamicTypeSize(...DynamicTypeSize.xLarge)
                        }
                    }
                    TextField("Notes", text: $note, axis: .vertical)
                }
                if sport == .strength { LiftFields(lifts: $lifts) }
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledContent("Perceived effort", value: effort == 0 ? "Unrated" : "\(effort)/10")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                            ForEach(1...10, id: \.self) { n in
                                Button {
                                    effort = effort == n ? 0 : n
                                } label: {
                                    Text("\(n)").font(.system(.body, design: .rounded, weight: .semibold))
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .foregroundStyle(effort == n ? Ink.paper : Ink.text)
                                        .background(effort == n ? Ink.text : Ink.raised, in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                                    .accessibilityLabel("Effort \(n) of 10")
                                    .accessibilityAddTraits(effort == n ? .isSelected : [])
                            }
                        }.sensoryFeedback(.selection, trigger: effort)
                        HStack { Text("1 · Very easy"); Spacer(); Text("10 · Maximum") }.font(.caption).foregroundStyle(Ink.muted)
                    }
                } footer: {
                    Text("Effort estimates strain for minutes without heart rate data. LifeOS stores your notes and ratings locally.")
                }
                if matching != nil || overlapping != nil {
                    Text("A \(sport.rawValue.lowercased()) workout already overlaps this time. Check History or change the time.")
                        .foregroundStyle(Ink.signal)
                }
                if let error { Text(error).foregroundStyle(Ink.signal) }
            }.scrollDismissesKeyboard(.interactively).navigationTitle("Log workout").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let session = PlanBlock(title: sport.rawValue, sport: sport, start: start, minutes: minutes,
                                                    detail: note, completed: true, workoutID: recorded?.id, actualMinutes: minutes, effort: effort == 0 ? nil : effort,
                                                    lifts: sport == .strength ? lifts : nil, manuallyLogged: true)
                            if journal.change({ data in
                                if data.blocks == nil { data.blocks = [] }
                                data.blocks?.append(session)
                            }) { dismiss() } else { error = "Could not save this workout." }
                        }.disabled(matching != nil || overlapping != nil || (sport == .strength && !lifts.allSatisfy(\.valid)))
                    }
                }
        }
    }
}

struct LiftSummary: View {
    let lifts: [Lift]
    var body: some View {
        let total = lifts.reduce(0) { $0 + $1.volume }
        let sets = lifts.reduce(0) { $0 + $1.sets }
        let reps = lifts.reduce(0) { $0 + $1.sets * $1.reps }
        Text("\(sets) sets · \(reps) reps" + (total > 0 ? " · \(total.amount) kg lifted" : ""))
            .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Ink.forest)
    }
}

struct LiftFields: View {
    @Binding var lifts: [Lift]
    var body: some View {
        Section {
            ForEach($lifts) { $lift in
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Exercise name", text: $lift.name).font(.headline)
                    Stepper("\(lift.sets) sets", value: $lift.sets, in: 1...99)
                    Stepper("\(lift.reps) reps per set", value: $lift.reps, in: 1...999)
                    HStack {
                        Text("Weight per rep")
                        TextField("Weight", value: $lift.kg, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text("kg").foregroundStyle(Ink.muted)
                    }
                    Button("Remove exercise", role: .destructive) {
                        let id = lift.id
                        lifts.removeAll { $0.id == id }
                    }.buttonStyle(.borderless).font(.footnote)
                }.padding(.vertical, 5)
            }
            Button("Add exercise", systemImage: "plus") { lifts.append(Lift()) }
            if !lifts.isEmpty { LiftSummary(lifts: lifts) }
        } header: { Text("Strength") }
        footer: { Text("Enter zero for bodyweight. Add a separate entry when the weight or reps change.") }
    }
}

struct LiftEditor: View {
    @EnvironmentObject private var journal: Journal
    @Environment(\.dismiss) private var dismiss
    let block: PlanBlock
    @State private var lifts: [Lift]
    @State private var error: String?
    init(block: PlanBlock) {
        self.block = block
        _lifts = State(initialValue: block.lifts ?? [])
    }
    var body: some View {
        NavigationStack {
            Form {
                LiftFields(lifts: $lifts)
                if let error { Text(error).foregroundStyle(Ink.signal) }
            }.navigationTitle("Exercises").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let index = journal.data.blocks?.firstIndex(where: { $0.id == block.id }),
                              journal.data.blocks?[index].lifts == block.lifts else {
                            error = "This session changed. Reopen it to edit your sets."
                            return
                        }
                        if journal.change({ $0.blocks?[index].lifts = lifts }) { dismiss() }
                        else { error = "Could not save exercises." }
                    }.disabled(!lifts.allSatisfy(\.valid))
                }
            }
        }
    }
}
