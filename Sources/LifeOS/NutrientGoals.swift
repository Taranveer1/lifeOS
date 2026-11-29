import Foundation

enum NutrientGroup: String, CaseIterable {
    case macros = "Macros", vitamins = "Vitamins", minerals = "Minerals"
}

struct Nutrient: Identifiable {
    // Catalog IDs are also the Open Food Facts nutrient keys.
    let id: String
    let name: String
    let unit: String
    let group: NutrientGroup
    init(_ id: String, _ name: String, _ unit: String, _ group: NutrientGroup) {
        self.id = id
        self.name = name
        self.unit = unit
        self.group = group
    }
    static let all: [Self] = [
        .init("energy-kcal", "Energy", "kcal", .macros), .init("proteins", "Protein", "g", .macros),
        .init("carbohydrates", "Carbohydrates", "g", .macros), .init("fat", "Fat", "g", .macros),
        .init("fiber", "Fiber", "g", .macros), .init("saturated-fat", "Saturated fat", "g", .macros),
        .init("sugars", "Total sugars", "g", .macros),
        .init("vitamin-a", "Vitamin A", "µg", .vitamins), .init("vitamin-c", "Vitamin C", "mg", .vitamins),
        .init("vitamin-d", "Vitamin D", "µg", .vitamins), .init("vitamin-e", "Vitamin E", "mg", .vitamins),
        .init("vitamin-k", "Vitamin K", "µg", .vitamins), .init("vitamin-b1", "Thiamin (B1)", "mg", .vitamins),
        .init("vitamin-b2", "Riboflavin (B2)", "mg", .vitamins), .init("vitamin-pp", "Niacin (B3)", "mg", .vitamins),
        .init("pantothenic-acid", "Pantothenic acid (B5)", "mg", .vitamins), .init("vitamin-b6", "Vitamin B6", "mg", .vitamins),
        .init("biotin", "Biotin", "µg", .vitamins), .init("vitamin-b9", "Folate (B9)", "µg", .vitamins),
        .init("vitamin-b12", "Vitamin B12", "µg", .vitamins),
        .init("calcium", "Calcium", "mg", .minerals), .init("iron", "Iron", "mg", .minerals),
        .init("magnesium", "Magnesium", "mg", .minerals), .init("zinc", "Zinc", "mg", .minerals),
        .init("sodium", "Sodium", "mg", .minerals), .init("potassium", "Potassium", "mg", .minerals),
        .init("phosphorus", "Phosphorus", "mg", .minerals), .init("iodine", "Iodine", "µg", .minerals),
        .init("selenium", "Selenium", "µg", .minerals), .init("copper", "Copper", "mg", .minerals),
        .init("manganese", "Manganese", "mg", .minerals), .init("chromium", "Chromium", "µg", .minerals),
        .init("molybdenum", "Molybdenum", "µg", .minerals)
    ]

    static func perHundred(from catalog: [String: Any]) -> [String: Double] {
        var result: [String: Double] = [:]
        for nutrient in all {
            guard let n = catalog[nutrient.id + "_100g"] as? NSNumber,
                  CFGetTypeID(n) != CFBooleanGetTypeID() else { continue }
            // The normalized OFF values are in grams for mass-based nutrients.
            let multiplier: Double = nutrient.unit == "mg" ? 1_000 : nutrient.unit == "µg" ? 1_000_000 : 1
            let value = n.doubleValue * multiplier
            if value.isFinite && value >= 0 { result[nutrient.id] = value }
        }
        return result
    }

    static func display(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...5)))
    }
}

struct NutrientTarget: Codable, Equatable {
    var amount: Double
    var limit = false
}

struct FoodEntry: Codable, Equatable {
    enum Basis: String, Codable, CaseIterable { case servings = "servings", grams = "g", milliliters = "ml" }
    var day: String
    var quantity = 1.0
    var basis = Basis.servings
    // Snapshot per serving, or per 100 g/ml as indicated by basis.
    var nutrients: [String: Double] = [:]
    var pantryBatchID: UUID?
    var multiplier: Double { basis == .servings ? quantity : quantity / 100 }
}

extension PantryBatch {
    var labelBasis: FoodEntry.Basis { unit == "ml" || unit == "L" ? .milliliters : .grams }

    func portion(on date: Date, batchID: UUID) -> FoodEntry {
        let values = nutrientsPerHundred ?? [:]
        return FoodEntry(day: FoodDate.key(date), quantity: values.isEmpty ? 1 : 100,
                         basis: values.isEmpty ? .servings : labelBasis,
                         nutrients: values, pantryBatchID: batchID)
    }
}

enum NutritionPeriod: String, CaseIterable {
    case day = "Day", week = "Week"

    func days(containing date: Date, calendar: Calendar = .current) -> ClosedRange<String> {
        let first = self == .week ? calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date : date
        let last = calendar.date(byAdding: .day, value: self == .week ? 6 : 0, to: first) ?? first
        return FoodDate.key(first, timeZone: calendar.timeZone)...FoodDate.key(last, timeZone: calendar.timeZone)
    }
}

struct IntakeTotal {
    var amount = 0.0
    var known = 0
    private(set) var byDay: [String: Double] = [:]
    init(_ nutrient: Nutrient, entries: [FoodEntry]) {
        for entry in entries {
            if let value = entry.nutrients[nutrient.id] {
                let consumed = value * entry.multiplier
                byDay[entry.day, default: 0] += consumed
                amount += consumed
                known += 1
            }
        }
    }
}

extension Planner {
    static let nutrientGoalsID = UUID(uuidString: "B67FC153-0C57-4590-96DE-D3B407B71801")!
    var nutrientGoalsRecord: Item {
        storedRecord(id: Self.nutrientGoalsID) ?? Item(id: Self.nutrientGoalsID, kind: .note, title: "Daily nutrient goals", nutrientGoals: [:])
    }
}
