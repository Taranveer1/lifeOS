import Foundation
import SwiftUI

enum Meal: String, Codable, CaseIterable {
    case breakfast = "Breakfast", lunch = "Lunch", dinner = "Dinner", snack = "Snack"
    var icon: String {
        switch self {
        case .breakfast: "sunrise"
        case .lunch: "sun.max"
        case .dinner: "moon.stars"
        case .snack: "leaf"
        }
    }
    static var current: Meal {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<11: .breakfast
        case 11..<16: .lunch
        case 16..<22: .dinner
        default: .snack
        }
    }
}

struct PackageServing: Codable, Hashable {
    var calories: Double
    var grams: Double?
    var description: String?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var milliliters: Double?
    var micronutrients: [Nutrient: Double]?
}

enum PortionUnit: String, CaseIterable {
    case servings = "Servings", grams = "Grams", milliliters = "Milliliters"

    var symbol: String { self == .grams ? "g" : self == .milliliters ? "mL" : "" }
}

enum Nutrient: String, Codable, CaseIterable {
    case fiber, sugars, addedSugars = "added-sugars", saturatedFat = "saturated-fat", transFat = "trans-fat", cholesterol
    case sodium, potassium, calcium, iron, magnesium, phosphorus, zinc, copper, manganese, selenium, iodine
    case vitaminA = "vitamin-a", vitaminC = "vitamin-c", vitaminD = "vitamin-d", vitaminE = "vitamin-e", vitaminK = "vitamin-k"
    case vitaminB1 = "vitamin-b1", vitaminB2 = "vitamin-b2", niacin = "vitamin-pp", vitaminB6 = "vitamin-b6"
    case folate = "vitamin-b9", vitaminB12 = "vitamin-b12", biotin, pantothenicAcid = "pantothenic-acid"

    static let labelDetails: [Self] = [.fiber, .sugars, .addedSugars, .saturatedFat, .transFat, .cholesterol]

    var title: String {
        switch self {
        case .vitaminB12: "Vitamin B12"
        case .vitaminB1: "Thiamin (B1)"
        case .vitaminB2: "Riboflavin (B2)"
        case .vitaminB6: "Vitamin B6"
        case .niacin: "Niacin (B3)"
        case .folate: "Folate (B9)"
        default: rawValue.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    var unit: String {
        switch self {
        case .fiber, .sugars, .addedSugars, .saturatedFat, .transFat: "g"
        case .vitaminA, .vitaminD, .vitaminK, .folate, .vitaminB12, .biotin, .selenium, .iodine: "µg"
        default: "mg"
        }
    }

    func fromGrams(_ value: Double) -> Double {
        switch unit {
        case "µg": value * 1_000_000
        case "mg": value * 1_000
        default: value
        }
    }
}

struct VolumeNutrition: Codable, Hashable {
    var calories: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var micronutrients: [Nutrient: Double]?
}

struct Food: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var kcal100: Double?
    var source: String
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var packageServing: PackageServing?
    var volume100: VolumeNutrition?
    var micronutrients100: [Nutrient: Double]?
    var brand: String?
    var productNutritionVersion: Int?
    func energy(_ grams: Double) -> Double { (kcal100 ?? 0) * grams / 100 }

    var metricUnits: [PortionUnit] {
        var units: [PortionUnit] = []
        if kcal100 != nil { units.append(.grams) }
        if volume100 != nil { units.append(.milliliters) }
        return units
    }

    func sizeIn(_ unit: PortionUnit) -> Double? {
        switch unit {
        case .servings: 1
        case .grams: packageServing?.grams
        case .milliliters: packageServing?.milliliters
        }
    }

    var withCatalogServing: Food {
        guard packageServing == nil, let standard = Catalog.byID[id]?.packageServing, let kcal100 else { return self }
        var copy = self
        copy.packageServing = standard
        if let grams = standard.grams { copy.packageServing?.calories = kcal100 * grams / 100 }
        return copy
    }

    var nutritionSummary: String {
        if let label = packageServing { return "\(label.calories.amount) calories per serving" }
        if let volume100 { return "\(volume100.calories.amount) calories per 100 mL" }
        return kcal100.map { "\($0.amount) calories per 100 g" } ?? "Nutrition unavailable"
    }

}

struct Serving: Equatable, Codable {
    var quantity: Int
    var calories: Double?
    var restaurant: String?
}
struct Entry: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var meal: Meal
    var food: Food
    var grams: Double
    var serving: Serving?
    var servingCount: Double?
    var milliliters: Double?
    var portionUnit: PortionUnit {
        if servingCount != nil || serving != nil { return .servings }
        return milliliters == nil ? .grams : .milliliters
    }
    var portionAmount: Double {
        servingCount ?? serving.map { Double($0.quantity) } ?? milliliters ?? grams
    }
    var portionLabel: String {
        if let count = servingCount { return "\(count.formatted()) " + (count == 1 ? "serving" : "servings") }
        if let milliliters { return "\(milliliters.amount) mL" }
        guard let serving else { return "\(grams.amount) g" }
        let portion = "\(serving.quantity) serving" + (serving.quantity == 1 ? "" : "s")
        return serving.restaurant.map { "\(portion) · \($0)" } ?? portion
    }
    var unknownEnergy: Bool {
        if servingCount != nil { return food.packageServing == nil }
        if let serving { return serving.calories == nil }
        return milliliters == nil ? food.kcal100 == nil : food.volume100 == nil
    }
    var energy: Double {
        if let servingCount, let label = food.packageServing { return servingCount * label.calories }
        if let milliliters { return (food.volume100?.calories ?? 0) * milliliters / 100 }
        return serving.map { ($0.calories ?? 0) * Double($0.quantity) } ?? food.energy(grams)
    }
    func nutrient(_ path: KeyPath<Food, Double?>) -> Double? {
        if let count = servingCount ?? serving.map({ Double($0.quantity) }), let label = food.packageServing {
            let amount = path == \.protein ? label.protein : path == \.carbs ? label.carbs : label.fat
            if let amount { return amount * count }
            if let ml = label.milliliters, let volume = volumeNutrient(path) { return volume * ml * count / 100 }
            guard label.grams != nil else { return nil }
        }
        if let milliliters { return volumeNutrient(path).map { $0 * milliliters / 100 } }
        return (food[keyPath: path] ?? Catalog.byID[food.id]?[keyPath: path]).map { $0 * grams / 100 }
    }

    private func volumeNutrient(_ path: KeyPath<Food, Double?>) -> Double? {
        guard let volume = food.volume100 else { return nil }
        return path == \.protein ? volume.protein : path == \.carbs ? volume.carbs : volume.fat
    }

    func micronutrient(_ nutrient: Nutrient) -> Double? {
        if let count = servingCount ?? serving.map({ Double($0.quantity) }), let label = food.packageServing {
            if let value = label.micronutrients?[nutrient] { return value * count }
            if let ml = label.milliliters, let value = food.volume100?.micronutrients?[nutrient] {
                return value * ml * count / 100
            }
            guard label.grams != nil else { return nil }
        }
        if let milliliters { return food.volume100?.micronutrients?[nutrient].map { $0 * milliliters / 100 } }
        return food.micronutrients100?[nutrient].map { $0 * grams / 100 }
    }
}

struct LoggedEnergy {
    let calories: Double?
    let isPartial: Bool

    init(_ entries: [Entry]) {
        let known = entries.filter { !$0.unknownEnergy }
        calories = known.isEmpty ? nil : known.reduce(0) { $0 + $1.energy }
        isPartial = known.count < entries.count
    }
}

struct WeighIn: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var kg: Double
}

enum Focus: String, Codable, CaseIterable {
    case meals = "Meal consistency", movement = "Daily movement", weight = "Weight trends"
    var days: [(String, String)] {
        switch self {
        case .meals:
            [("Start with one meal", "Weigh one ingredient and log it at your next meal."),
             ("Repeat a familiar meal", "Use a recent food and adjust the grams to match today’s portion."),
             ("Build a plate", "Log each part of one meal, including its dressing or cooking oil."),
             ("Read a label", "Scan a packaged food and check its energy against the label."),
             ("Try a new ingredient", "Find a food you have not logged yet and weigh your portion."),
             ("Capture your routine", "Log your usual meals across the day."),
             ("Review your week", "Look back through your journal and pick one meal to keep logging.")]
        case .movement:
            [("Find your baseline", "Check today’s steps in Activity or take a comfortable walk."),
             ("Choose a time", "Set aside a time for a short walk that fits your day."),
             ("Pair a walk with lunch", "Try a comfortable walk after a meal."),
             ("Take an easy day", "Choose a gentle stretch or an easy break from sitting."),
             ("Revisit a favorite", "Repeat a movement session you enjoyed this week."),
             ("Try a different route", "Choose a new route or a different activity you enjoy."),
             ("Review your activity", "Look over your workouts and choose a session for next week.")]
        case .weight:
            [("Record a starting point", "Add a weigh-in using your usual scale."),
             ("Choose a routine", "Pick a consistent time and place for future weigh-ins."),
             ("Log a familiar breakfast", "Weigh and log the main ingredient in your usual breakfast."),
             ("Add another point", "Record a weigh-in under similar conditions."),
             ("Look at your activity", "Review your recent movement alongside your food journal."),
             ("Revisit a meal", "Log a familiar meal using its measured portions."),
             ("Read the trend", "Review your weight chart across the week and choose your next check-in.")]
        }
    }
}

struct Program: Codable {
    var focus: Focus
    var start: Date
    var completed: Set<Int> = []
    func index(on date: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: date)).day ?? 0
    }
}

struct FocusLogEntry: Codable, Equatable, Identifiable {
    let id: UUID
    let title: String
    let minutes: Double
    let completedAt: Date
    var taskKey: String?
}

struct JournalData: Codable {
    var orders: [SavedOrder]?
    var fuelTargets: [String:Int]?
    func goal(on day:Date) -> Int? { fuelTargets?[PlanningLane.dayKey(day)] ?? calorieTarget }
    var heightCM: Double?
    var weightGoal: Double?
    var entries: [Entry] = []
    var weights: [WeighIn] = []
    var library: [Food] = []
    var removedFoodIDs: Set<String>?
    var calorieTarget: Int?
    var macroGoals: MacroGoals?
    var program: Program?
    var pantry: [PantryBatch]?
    var race: RaceProfile?
    var blocks: [PlanBlock]?
    var pendingPublication: PendingPublication?
    var reviewFuelTargets: Bool?
    var focusTimer: TaskClock?
    var focusLog: [FocusLogEntry]?
    var checkIns: [String: [String]]?
    var taskOrder: [String]?
    var estimates: [String: Int]?
    var reminders: ReminderSettings?

    mutating func startFocus(key: String, title: String, minutes: Int, at date: Date = .now) {
        if let current = focusTimer {
            guard current.key != key else { return }
            finishFocus(at: date)
        }
        focusTimer = TaskClock(key: key, title: title, minutes: minutes, started: date)
    }

    mutating func finishFocus(at date: Date) {
        guard let clock = focusTimer else { return }
        let entry = FocusLogEntry(id: UUID(), title: clock.title, minutes: clock.elapsedMinutes(at: date), completedAt: date, taskKey: clock.key)
        focusLog = [entry] + (focusLog ?? [])
        focusTimer = nil
    }

    mutating func rememberFood(_ food: Food, restoring: Bool) {
        if restoring { removedFoodIDs?.remove(food.id) }
        guard removedFoodIDs?.contains(food.id) != true else { return }
        library.removeAll { $0.id == food.id }
        library.insert(food, at: 0)
    }
}

struct MacroGoals: Codable, Equatable {
    var protein: Int?
    var carbs: Int?
    var fat: Int?
}

extension Journal {
    func finishFocus(for key: String, at date: Date = .now) {
        guard data.focusTimer?.key == key else { return }
        change { $0.finishFocus(at: date) }
    }

    func focusMinutesToday(_ day: Date = .now) -> (sessions: Int, minutes: Double) {
        let today = (data.focusLog ?? []).filter { Calendar.current.isDate($0.completedAt, inSameDayAs: day) }
        return (today.count, today.reduce(0) { $0 + $1.minutes })
    }
}

@MainActor final class Journal: ObservableObject {
    @Published private(set) var data = JournalData()
    @Published var error: String?
    let file: URL
    private(set) var snapshotDay: String?
    @Published private(set) var snapshotWarning: String?
    var snapshots: [URL] {
        ["before-restore", "previous", "older"].map { file.appendingPathExtension($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    private func snapshot(beforeRestore: Bool) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let today = PlanningLane.dayKey(.now)
        let previous = file.appendingPathExtension("previous")
        if !beforeRestore {
            if today == snapshotDay { return }
            if let time = try? previous.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                if Calendar.current.isDateInToday(time) { snapshotDay = today; return }
                try Data(contentsOf: previous).write(to: file.appendingPathExtension("older"), options: [.atomic, .completeFileProtection])
            }
        }
        let target = beforeRestore ? file.appendingPathExtension("before-restore") : previous
        try Data(contentsOf: file).write(to: target, options: [.atomic, .completeFileProtection])
        if !beforeRestore { snapshotDay = today }
    }

    func restore(_ contents: JournalData) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = try encoder.encode(contents)
        // An immediate retry must leave the original recovery point intact.
        if readable, FileManager.default.fileExists(atPath: file.path), try encoder.encode(data) == encoded { return }
        try snapshot(beforeRestore: true)
        try encoded.write(to: file, options: [.atomic, .completeFileProtection])
        readFailed = false
        data = contents
        error = nil
    }
    var readable: Bool { !readFailed }
    private var readFailed = false
    init(file override: URL? = nil) {
        let directory = URL.applicationSupportDirectory
        #if DEBUG
        if let override { file = override }
        else if let testID = ProcessInfo.processInfo.environment["SAVOR_UI_TEST"], let id = UUID(uuidString: testID) {
            file = FileManager.default.temporaryDirectory.appending(path: "Savor-\(id).json")
        } else {
            file = directory.appending(path: "Savor-journal.json")
        }
        #else
        file = override ?? directory.appending(path: "Savor-journal.json")
        #endif
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                data = try JSONDecoder().decode(JournalData.self, from: Data(contentsOf: file))
                if let clock = data.focusTimer, clock.originalDuration == nil {
                    let savedEstimate = Double(data.estimates?[clock.key] ?? 25) * 60
                    data.focusTimer?.originalDuration = max(clock.remaining, savedEstimate)
                }
            }
        } catch {
            readFailed = true
            self.error = "Your journal could not be opened. Reopen LifeOS to try again."
        }
    }
    @discardableResult func change(_ edit: (inout JournalData) -> Void) -> Bool {
        guard !readFailed else { error = "Reopen LifeOS to load your journal before saving."; return false }
        do { try snapshot(beforeRestore: false); snapshotWarning = nil }
        catch { snapshotWarning = "Local recovery copy failed. Check storage and export a backup." }
        var next = data
        edit(&next)
        do {
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
            data = next
            return true
        } catch {
            self.error = "Your changes could not be saved. Check your available storage and try again."
            return false
        }
    }
    func save(_ entry: Entry) -> Bool {
        change { state in
            let isNew = !state.entries.contains { $0.id == entry.id }
            state.entries.removeAll { $0.id == entry.id }
            state.entries.append(entry)
            state.rememberFood(entry.food, restoring: isNew)
        }
    }
    func removeFromLibrary(_ food: Food) -> Bool {
        change { state in
            state.library.removeAll { $0.id == food.id }
            state.removedFoodIDs = (state.removedFoodIDs ?? []).union([food.id])
        }
    }
    var recentPortions: [Entry] {
        var seen = data.removedFoodIDs ?? []
        var portions = [Entry]()
        for entry in data.entries.reversed() where seen.insert(entry.food.id).inserted {
            portions.append(entry)
            if portions.count == 6 { break }
        }
        return portions
    }
    func copyEntries(_ source: [Entry], to day: Date, meal: Meal) -> [Entry] {
        let copies = source.map {
            Entry(date: day, meal: meal, food: $0.food, grams: $0.grams, serving: $0.serving,
                  servingCount: $0.servingCount, milliliters: $0.milliliters)
        }
        guard !copies.isEmpty, change({ $0.entries.append(contentsOf: copies) }) else { return [] }
        return copies
    }
    func entries(on date: Date) -> [Entry] {
        data.entries.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }
}

enum Catalog {
    static let foods: [Food] = {
        guard let url = Bundle.main.url(forResource: "Foods", withExtension: "json"),
              let data = try? Data(contentsOf: url), let rows = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { return [] }
        return rows.compactMap { row in
            guard row.count >= 3, let id = row[0] as? Int, let name = row[1] as? String, let calories = row[2] as? Double else { return nil }
            var food = Food(id: "usda-\(id)", name: name.replacingOccurrences(of: " (Includes foods for USDA's Food Distribution Program)", with: ""), kcal100: calories, source: "USDA FoodData Central", protein: row.count > 3 ? row[3] as? Double : nil, carbs: row.count > 4 ? row[4] as? Double : nil, fat: row.count > 5 ? row[5] as? Double : nil)
            if row.count >= 8, let grams = row[6] as? Double, let description = row[7] as? String {
                food.packageServing = PackageServing(calories: food.energy(grams), grams: grams, description: description)
            }
            return food
        }
    }()
    static let byID = Dictionary(uniqueKeysWithValues: foods.map { ($0.id,$0) })
    private static let staples: [Food] = [173944, 171688, 171477, 168917, 171705, 170567, 173757, 170187].compactMap { id in
        foods.first { $0.id == "usda-\(id)" }
    }
    private static let index = foods.map { food in
        let name = food.name.lowercased()
        return (food: food, name: name, rank: name.count + (name.contains("raw") ? 0 : 30))
    }.sorted { ($0.rank, $0.name, $0.food.id) < ($1.rank, $1.name, $1.food.id) }

    static func search(_ input: String, recent: [Food], includeRestaurants: Bool = false) -> [Food] {
        let recent = recent.map(\.withCatalogServing)
        let tokens = RestaurantCatalog.words(input)
        guard let first = tokens.first else { return unique(Array(recent.prefix(8)) + staples) }
        func matches(_ name: String) -> Bool { tokens.allSatisfy(name.contains) }
        let saved = recent.filter { matches(RestaurantCatalog.words([$0.brand, $0.name].compactMap { $0 }.joined(separator: " ")).joined(separator: " ")) }
        let brandSearch = includeRestaurants && OrderReader.menus.keys.contains {
            RestaurantCatalog.words($0).allSatisfy(tokens.contains)
        }
        let menu = includeRestaurants ? RestaurantCatalog.search(input, limit: brandSearch ? 60 : 20) : []
        var results = unique(saved + menu)
        var seen = Set(results.map(\.id))
        for prefixOnly in [true, false] {
            for row in index where row.name.hasPrefix(first) == prefixOnly && matches(row.name) {
                if results.count >= 60 { return Array(results.prefix(60)) }
                if seen.insert(row.food.id).inserted { results.append(row.food) }
            }
        }
        return Array(results.prefix(60))
    }
    private static func unique(_ foods: [Food]) -> [Food] {
        var seen = Set<String>()
        return foods.filter { seen.insert($0.id).inserted }
    }
}

extension Double {
    var amount: String { formatted(.number.precision(.fractionLength(0...1))) }
    var whole: String { formatted(.number.precision(.fractionLength(0))) }
}
