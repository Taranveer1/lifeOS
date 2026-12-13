import SwiftUI
import HealthKit

struct ActivitySession: Identifiable {
    var id: UUID
    var date: Date
    var minutes: Double
    var km: Double?
    var bpm: Double?
    var name: String
    var endDate: Date?
}

@MainActor final class ActivityStore: ObservableObject {
    @Published var requested = UserDefaults.standard.bool(forKey: "SavorRequestedHealth")
    @Published var steps: Double?
    @Published var energy: Double?
    @Published var sleepMinutes: Double?
    @Published var exerciseMinutes: Double?
    @Published var workouts: [ActivitySession] = []
    @Published var message: String?
    @Published var updated: Date?
    @Published var loading = false
    @Published var trends: [String: [DailyReading]] = [:]
    var dailyIndex = [String:[Date:Double]]()
    var elevatedMinutes = [Date:Set<Int>]()
    var minutePeaks = [Int: Double]()
    var pulseMinutes = [Date:Set<Int>]()
    var workoutsByDay = [Date:[ActivitySession]]()
    private var historyLoaded: Date?
    let store = HKHealthStore()
    private let stepsType = HKQuantityType(.stepCount)
    private let energyType = HKQuantityType(.activeEnergyBurned)
    private let sleepType = HKCategoryType(.sleepAnalysis)
    private let exerciseType = HKQuantityType(.appleExerciseTime)
    private var revision = UUID()

    enum AccessGroup: String, CaseIterable {
        case wellness = "All wellness metrics", recovery = "Sleep & recovery", training = "Training", nutrition = "Body & nutrition"
        var types: Set<HKObjectType> {
            var types = Set<HKObjectType>()
            if self == .wellness || self == .recovery {
                types.insert(HKCategoryType(.sleepAnalysis))
                for id: HKQuantityTypeIdentifier in [.restingHeartRate,.heartRateVariabilitySDNN,.respiratoryRate] { types.insert(HKQuantityType(id)) }
            }
            if self == .wellness || self == .training {
                types.insert(HKObjectType.workoutType())
                for id: HKQuantityTypeIdentifier in [.vo2Max,.heartRate,.activeEnergyBurned,.stepCount,.appleExerciseTime] { types.insert(HKQuantityType(id)) }
            }
            if self == .wellness || self == .nutrition {
                for id: HKQuantityTypeIdentifier in [.bodyMass,.bodyFatPercentage,.dietaryEnergyConsumed,.dietaryProtein,.dietaryCarbohydrates,.dietaryFatTotal] { types.insert(HKQuantityType(id)) }
            }
            return types
        }
    }
    func connect(_ group: AccessGroup = .wellness) async {
        guard HKHealthStore.isHealthDataAvailable() else { message = "Apple Health is unavailable on this device."; return }
        do {
            try await store.requestAuthorization(toShare: [], read: group.types)
            historyLoaded = nil
            requested = true
            UserDefaults.standard.set(true, forKey: "SavorRequestedHealth")
            await refresh()
        } catch { message = "Apple Health access could not be requested. Check Settings and try again." }
    }
    func rebuildHistory() async { historyLoaded = nil; await refresh() }
    func refresh() async {
        guard requested, HKHealthStore.isHealthDataAvailable() else { return }
        let token = UUID()
        revision = token
        loading = true
        defer { if revision == token { loading = false } }
        let now = Date.now, cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let today = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictStartDate)
        let historyThroughToday = HKQuery.predicateForSamples(withStart:nil,end:now)
        async let stepCount = sum(stepsType, unit: .count(), predicate: today)
        async let active = sum(energyType, unit: .kilocalorie(), predicate: today)
        async let exercise = sum(exerciseType, unit: .minute(), predicate: today)
        async let sleep = overnightSleep(now: now, calendar: cal)
        let query = HKSampleQueryDescriptor(predicates: [.workout(historyThroughToday)], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        let full = historyLoaded.map { !cal.isDate($0,inSameDayAs:now) } ?? true
        let since = cal.date(byAdding: .day, value: full ? -41 : -2, to: start)!
        async let current = historyWindow(from: since, to: now)
        async let sessions = query.result(for: store)
        let (s, e, minutes, rest) = await (stepCount, active, exercise, sleep)
        let recent = try? await sessions
        let window = await current
        guard revision == token, !Task.isCancelled else { return }
        merge(window, from: since, until: nil)
        steps = s; energy = e; exerciseMinutes = minutes; sleepMinutes = rest
        workouts = (recent ?? []).map { w in
            ActivitySession(id: w.uuid, date: w.startDate, minutes: w.duration / 60, km: w.totalDistance?.doubleValue(for: .meterUnit(with: .kilo)), bpm: w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())), name: Self.name(w.workoutActivityType), endDate: w.endDate)
        }
        workoutsByDay = Dictionary(grouping:workouts) { cal.startOfDay(for:$0.date) }
        updated = now
        message = (s == nil && e == nil && minutes == nil && rest == nil && workouts.isEmpty) ? "No shared activity yet. Check LifeOS access in Health, or record activity with your iPhone or Apple Watch." : nil
        if full {
            let oldest = cal.date(byAdding: .day, value: -364, to: start)!
            let archive = await historyWindow(from: oldest, to: since)
            guard revision == token, !Task.isCancelled else { return }
            merge(archive, from: oldest, until: since)
            historyLoaded = now
        }
    }

    private struct HistoryWindow {
        var readings: [String: [DailyReading]]
        var peaks: [Int: Double]
        var pulse: [Date: Set<Int>]
        var elevated: [Date: Set<Int>]
    }

    private func historyWindow(from start: Date, to end: Date) async -> HistoryWindow {
        async let metrics = loadTrends(from: start, to: end)
        async let heart = loadPulse(from: start, to: end)
        let (load, pulse, elevated, peaks) = await heart
        let readings = await metrics.merging(load) { _, new in new }
        return HistoryWindow(readings: readings, peaks: peaks, pulse: pulse, elevated: elevated)
    }

    private func merge(_ window: HistoryWindow, from start: Date, until end: Date?) {
        func belongs(_ day: Date) -> Bool { day >= start && (end.map { day < $0 } ?? true) }
        let midnight = Calendar.current.startOfDay(for:)
        let oldest = Calendar.current.date(byAdding: .day, value: -364, to: midnight(.now))!
        var index = dailyIndex
        for key in Set(index.keys).union(window.readings.keys) {
            var values = (index[key] ?? [:]).filter { $0.key >= oldest && !belongs($0.key) }
            for point in window.readings[key] ?? [] {
                let day = midnight(point.date)
                if belongs(day) { values[day] = point.value }
            }
            index[key] = values
        }
        let lower = Int(start.timeIntervalSince1970 / 60)
        let upper = end.map { Int($0.timeIntervalSince1970 / 60) } ?? Int.max
        let first = Int(oldest.timeIntervalSince1970 / 60)
        minutePeaks = minutePeaks.filter { $0.key >= first && !((lower..<upper).contains($0.key)) }
        minutePeaks.merge(window.peaks) { _, new in new }
        dailyIndex = index
        trends = index.mapValues { values in
            values.map { DailyReading(date: $0.key, value: $0.value) }.sorted { $0.date < $1.date }
        }
        pulseMinutes = pulseMinutes.filter { $0.key >= oldest && !belongs($0.key) }.merging(window.pulse.filter { belongs($0.key) }) { _, new in new }
        elevatedMinutes = elevatedMinutes.filter { $0.key >= oldest && !belongs($0.key) }.merging(window.elevated.filter { belongs($0.key) }) { _, new in new }
    }
    private func sum(_ type: HKQuantityType, unit: HKUnit, predicate: NSPredicate) async -> Double? {
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: predicate), options: .cumulativeSum)
        return try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }
    private func overnightSleep(now: Date, calendar: Calendar) async -> Double? {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: yesterday),
              let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today) else { return nil }
        let end = min(now, noon)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleepType, predicate: predicate)], sortDescriptors: [])
        guard let samples = try? await query.result(for: store) else { return nil }
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        let intervals = samples.compactMap { sample -> DateInterval? in
            let a = max(start, sample.startDate), b = min(end, sample.endDate)
            guard asleep.contains(sample.value), b > a else { return nil }
            return DateInterval(start: a, end: b)
        }
        return Self.sleepDuration(intervals)
    }
    nonisolated static func sleepDuration(_ intervals: [DateInterval]) -> Double? {
        let sorted = intervals.sorted { $0.start < $1.start }
        guard var merged = sorted.first else { return nil }
        var seconds = 0.0
        for period in sorted.dropFirst() {
            if period.start <= merged.end { merged.end = max(merged.end, period.end) }
            else { seconds += merged.duration; merged = period }
        }
        return (seconds + merged.duration) / 60
    }
    nonisolated static func duration(_ minutes: Double?) -> String {
        guard let minutes, minutes.isFinite, minutes >= 0, minutes < Double(Int.max) else { return "—" }
        if minutes > 0 && minutes < 1 { return "<1 min" }
        let m = Int(minutes.rounded())
        if m < 60 { return "\(m) min" }
        return m.isMultiple(of: 60) ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }
    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: "Walk"
        case .running: "Run"
        case .cycling: "Cycling"
        case .swimming: "Swim"
        case .hiking: "Hike"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength training"
        case .yoga: "Yoga"
        case .highIntensityIntervalTraining: "Interval training"
        case .pilates: "Pilates"
        case .rowing: "Rowing"
        case .dance: "Dance"
        default: "Workout"
        }
    }
}
