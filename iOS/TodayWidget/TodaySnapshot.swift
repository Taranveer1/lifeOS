import ActivityKit
import Foundation
import Security

struct TodaySnapshot: Codable, Hashable {
  struct Workout: Codable, Hashable {
    var title: String
    var start: Date
    var end: Date
  }
  let day: Date
  let calories: Int
  let goal: Int?
  let partial: Bool
  var hasKnownCalories: Bool?
  let tasks: Int?
  let scheduled: [Workout]
  let hadTraining: Bool
  let finishedTraining: Bool
  var updated: Date
  private var showsCalories: Bool { hasKnownCalories ?? (calories > 0) }
  var foodLabel: String {
    guard showsCalories else {
      if partial { return "Calories unknown" }
      return hasKnownCalories == nil ? "No calories recorded" : "No food logged"
    }
    if partial { return "Known calories" }
    return goal.map { calories > $0 ? "Calories over" : "Calories left" } ?? "Calories logged"
  }
  var food: String {
    guard showsCalories else { return "—" }
    return String(partial ? calories : goal.map { abs($0 - calories) } ?? calories)
  }
  var foodSummary: String { showsCalories ? "\(food) \(foodLabel.lowercased())" : foodLabel }
  func workout(at date: Date) -> Workout? { scheduled.first { $0.end > date } }
  func training(at date: Date) -> String {
    workout(at: date)?.title
      ?? (finishedTraining ? "Training complete" : hadTraining ? "No more sessions" : "No training planned")
  }
  static func blank(at date: Date) -> Self {
    .init(
      day: Calendar.current.startOfDay(for: date), calories: 0, goal: nil, partial: false, hasKnownCalories: false,
      tasks: nil, scheduled: [], hadTraining: false, finishedTraining: false, updated: .distantPast)
  }
}

struct TodayActivity: ActivityAttributes {
  typealias ContentState = TodaySnapshot
  var day: Date
}

enum SnapshotStorage {
  // Both app IDs have the same team-prefixed Keychain access group.
  private static var query: [String: Any] {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "LifeOS.Today",
      kSecAttrAccount as String: "snapshot",
    ]
    if let group = Bundle.main.object(forInfoDictionaryKey: "TodayKeychainGroup") as? String {
      q[kSecAttrAccessGroup as String] = group
    }
    return q
  }
  static func read() -> [TodaySnapshot] {
    var q = query
    q[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data
    else { return [] }
    return (try? JSONDecoder().decode([TodaySnapshot].self, from: data)) ?? []
  }
  @discardableResult static func save(_ snapshot: [TodaySnapshot]) -> Bool {
    guard let data = try? JSONEncoder().encode(snapshot) else { return false }
    let attrs: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      return SecItemAdd(query.merging(attrs) { _, v in v } as CFDictionary, nil) == errSecSuccess
    }
    return status == errSecSuccess
  }
}
