import Foundation

enum Sport: String, Codable, CaseIterable, Identifiable {
  case swim = "Swim"
  case bike = "Ride"
  case run = "Run"
  case strength = "Strength"
  case focus = "Focus"
  var id: Self { self }
  var symbol: String {
    switch self {
    case .swim: "figure.pool.swim"
    case .bike: "bicycle"
    case .run: "figure.run"
    case .strength: "dumbbell"
    case .focus: "timer"
    }
  }
}
struct Lift: Codable, Equatable, Identifiable {
  var id = UUID()
  var name = ""
  var sets = 3
  var reps = 8
  var kg = 0.0
  var volume: Double { Double(sets) * Double(reps) * kg }
  var valid: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && kg.isFinite && kg >= 0 &&
    (1...99).contains(sets) && (1...999).contains(reps)
  }
}

struct PlanBlock: Codable, Identifiable, Equatable {
  var id = UUID()
  var title: String
  var sport: Sport
  var start: Date
  var minutes: Int
  var detail: String
  var completed = false
  var workoutID: UUID?
  var startedAt: Date?
  var actualMinutes: Int?
  var effort: Int?
  var taskKey: String?
  var eventID: String?
  var qualityMinutes: Int?
  var lifts: [Lift]?
  var manuallyLogged: Bool?
  var end: Date { start.addingTimeInterval(Double(minutes * 60)) }
}
struct RaceProfile: Codable {
  var recentEfforts: [TrainingExposure]?
  var recoveryWeek: Bool?
  var focusSport: String?
  var openGoal: Bool?
  var distance = "70.3"
  var raceDate = Calendar.current.date(byAdding: .weekOfYear, value: 24, to: .now)!
  var days: Set<Int> = [2, 3, 5, 7]
  var longDay = 7
  var hours = 6
  var startHour = 7
  var swim = 30, bike = 90, run = 45
  var pool = true
  var learning = false

  func issue(from now: Date = .now) -> String? {
    let weeks =
      Calendar.current.dateComponents([.weekOfYear], from: now, to: raceDate).weekOfYear ?? 0
    if discipline != "Triathlon" || openGoal == true {
      if days.count < (discipline == "Triathlon" ? 3 : 2) || !days.contains(longDay) {
        return "Choose training days including your long-session day."
      }
      if (discipline == "Triathlon" || discipline == "Swim") && !pool {
        return "Choose a regular swim location."
      }
      if weeks < 2 { return "Allow at least two weeks for a plan." }
      return nil
    }
    if !pool { return "Add a regular swim day with pool access before creating a triathlon plan." }
    if days.count < 3 || !days.contains(longDay) {
      return "Choose at least three training days, including your long-session day."
    }
    let novice = learning || swim == 0 || bike == 0 || run == 0
    if weeks < (distance == "70.3" ? (novice ? 20 : 12) : (novice ? 24 : 20)) {
      return "Choose a later race date to allow time for a build, recovery weeks, and taper."
    }
    if hours < (distance == "70.3" ? 4 : 7) {
      return "Increase your available hours or choose a shorter race distance."
    }
    return nil
  }
  func sessions(from now: Date = .now, calendar: Calendar = .current) -> [PlanBlock] {
    schedule(from: now, calendar: calendar)
  }
}
struct TaskClock: Codable {
  var key: String
  var title: String
  var remaining: Double
  var started: Date?
  var originalDuration: TimeInterval?

  init(key: String, title: String, minutes: Int, started: Date) {
    self.key = key
    self.title = title
    self.remaining = Double(minutes) * 60
    self.started = started
    self.originalDuration = remaining
  }

  var duration: TimeInterval { originalDuration ?? remaining }
  func seconds(_ now: Date) -> Double {
    max(0, remaining - (started.map { max(0, now.timeIntervalSince($0)) } ?? 0))
  }
  func elapsedMinutes(at date: Date) -> Double { max(0, duration - seconds(date)) / 60 }
}
struct ReminderSettings: Codable, Equatable {
  var meals: Bool?, tasks: Bool?, training: Bool?, pantry: Bool?, morning: Bool?
  var enabled = false
  var digest = 7
  var breakfast = 9, lunch = 13, dinner = 19
  var quietStart = 22, quietEnd = 7
  var lead = 15
  func permits(_ date: Date) -> Bool {
    let h = Calendar.current.component(.hour, from: date)
    return quietStart == quietEnd
      || (quietStart > quietEnd
        ? (h >= quietEnd && h < quietStart) : (h < quietStart || h >= quietEnd))
  }
}
