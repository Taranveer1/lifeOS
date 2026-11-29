import Foundation

struct PantryBatch: Codable, Equatable {
    var barcode = ""
    var ingredient = ""
    var amount = 1.0
    var unit = "packages"
    var location = "Pantry"
    var packageDate: String?
    var dateLabel = "Use by"
    var packageSize: String?
    var labelNutrition: String?
    var nutrientsPerHundred: [String: Double]?

    var quantityLabel: String {
        let label = amount == 1 ? (["pieces": "piece", "packages": "package"][unit] ?? unit) : unit
        return amount.formatted() + " " + label
    }

    func daysUntilDate(on day: Date) -> Int? {
        guard let packageDate, let date = FoodDate.parse(packageDate) else { return nil }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: day), to: date).day
    }
}

enum FoodDate {
    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        return f
    }
    static func key(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = formatter()
        f.timeZone = timeZone
        return f.string(from: date)
    }
    static func parse(_ key: String) -> Date? {
        let f = formatter()
        guard let date = f.date(from: key), f.string(from: date) == key else { return nil }
        return date
    }
}

struct SavedMeal: Codable, Equatable {
    var ingredients: [String] = []
    var minutes = 20
}

struct WorkoutSession: Codable, Equatable {
    var activity = "Strength"
    var minutes = 45
}

extension Planner {
    func saveNutrition(_ draft: Item) throws {
        guard let workspace else { throw PlannerError.message("Choose a LifeOS workspace first.") }
        var record = draft
        record.title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !record.title.isEmpty else { throw PlannerError.message("Enter a name.") }
        if let goals = record.nutrientGoals {
            guard record.id == Self.nutrientGoalsID,
                  goals.values.allSatisfy({ $0.amount.isFinite && $0.amount > 0 }) else {
                throw PlannerError.message("Enter a positive daily target or clear the field.")
            }
            record.groupType = "Nutrient goals"
        } else if let entry = record.foodEntry {
            guard FoodDate.parse(entry.day) != nil, entry.quantity.isFinite, entry.quantity > 0,
                  !entry.nutrients.isEmpty, entry.nutrients.values.allSatisfy({ $0 >= 0 && $0.isFinite && ($0 * entry.multiplier).isFinite }) else {
                throw PlannerError.message("Enter a date, a positive portion and at least one nutrient amount.")
            }
            record.groupType = "Food log"
        } else if let batch = record.grocery {
            guard batch.amount.isFinite, batch.amount >= 0,
                  batch.packageDate.map({ FoodDate.parse($0) != nil }) ?? true else {
                throw PlannerError.message("Check the quantity and package date.")
            }
            record.groupType = "Pantry batch"
        } else if let meal = record.meal {
            guard !meal.ingredients.isEmpty, (1...1440).contains(meal.minutes) else { throw PlannerError.message("Add ingredients and a cooking time of 1–1440 minutes.") }
            record.groupType = "Saved recipe"
        } else if let workout = record.workout {
            guard (1...1440).contains(workout.minutes), record.date != nil else {
                throw PlannerError.message("Enter a workout date and duration of 1–1440 minutes.")
            }
            record.groupType = "Workout"
        } else { throw PlannerError.message("This record has no pantry or training details.") }
        try workspace.write(record)
        reloadDisk()
    }
}

struct MealIdea: Identifiable {
    let name: String
    let minutes: Int
    let ingredients: [String]
    let instructions: String
    var sourceID: UUID? = nil
    var id: String { sourceID?.uuidString ?? name }
    static let recipes: [MealIdea] = [
        .init(name: "Banana oatmeal", minutes: 10, ingredients: ["Oats", "Banana"], instructions: "Simmer oats in water according to the packet. Mash in half the banana and slice the rest on top."),
        .init(name: "Yogurt and berry bowl", minutes: 5, ingredients: ["Yogurt", "Berries"], instructions: "Spoon yogurt into a bowl and top with washed berries."),
        .init(name: "Peanut butter banana toast", minutes: 5, ingredients: ["Bread", "Peanut butter", "Banana"], instructions: "Toast the bread, spread with peanut butter and finish with banana slices."),
        .init(name: "Spinach omelet", minutes: 15, ingredients: ["Eggs", "Spinach"], instructions: "Wilt washed spinach in a nonstick pan with a splash of water. Add beaten eggs, cook until set and fold."),
        .init(name: "Tomato pasta", minutes: 25, ingredients: ["Pasta", "Tomatoes"], instructions: "Cook pasta according to the packet. Simmer chopped tomatoes with a little pasta water, then toss together."),
        .init(name: "Tuna and bean salad", minutes: 10, ingredients: ["Canned tuna", "Cooked beans", "Lemon"], instructions: "Drain the tuna and cooked beans, toss together and finish with lemon juice."),
        .init(name: "Bean and rice bowl", minutes: 25, ingredients: ["Rice", "Cooked beans", "Salsa"], instructions: "Cook rice according to the packet. Warm cooked beans, spoon over the rice and add salsa."),
        .init(name: "Cheese quesadilla", minutes: 10, ingredients: ["Tortillas", "Cheese"], instructions: "Fill a tortilla with grated cheese, fold and toast in a dry pan on both sides until melted."),
        .init(name: "Spinach and tofu rice bowl", minutes: 25, ingredients: ["Tofu", "Spinach", "Rice"], instructions: "Cook the rice. Cube and brown tofu in a nonstick pan, add spinach to wilt and serve over rice."),
        .init(name: "Tomato and egg toast", minutes: 15, ingredients: ["Tomatoes", "Eggs", "Bread"], instructions: "Soften diced tomatoes in a pan. Stir in beaten eggs until set and spoon over toast.")
    ]
    static let staples = Set(recipes.flatMap(\.ingredients)).sorted()
    static func guessIngredient(_ name: String) -> String {
        let aliases = ["rolled oats": "Oats", "oatmeal": "Oats", "egg": "Eggs", "egg carton": "Eggs",
                       "banana": "Banana", "bananas": "Banana", "blueberries": "Berries", "strawberries": "Berries",
                       "greek yogurt": "Yogurt", "tomato": "Tomatoes", "tortilla": "Tortillas",
                       "canned beans": "Cooked beans", "cheddar": "Cheese"]
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return aliases[value] ?? staples.first { $0.lowercased() == value } ?? ""
    }

    struct Match: Identifiable {
        let recipe: MealIdea
        let missing: [String]
        let useFirst: [String]
        var id: String { recipe.id }
    }
    static func suggestions(_ items: [Item], on date: Date = .now) -> [Match] {
        func key(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var stocked = Set<String>()
        var soon = Set<String>()
        for item in items where !item.deleted {
            guard let batch = item.grocery, batch.amount > 0 else { continue }
            let days = batch.daysUntilDate(on: date)
            guard (days ?? 0) >= 0 else { continue }
            for ingredient in [item.title, batch.ingredient] where !ingredient.isEmpty {
                stocked.insert(key(ingredient))
                if let days, days <= 3 { soon.insert(key(ingredient)) }
            }
        }
        let personal = items.compactMap { item -> MealIdea? in
            guard !item.deleted, let meal = item.meal else { return nil }
            return MealIdea(name:item.title, minutes:meal.minutes, ingredients:meal.ingredients, instructions:item.body, sourceID:item.id)
        }
        return (recipes + personal).compactMap { recipe in
            let missing = recipe.ingredients.filter { !stocked.contains(key($0)) }
            guard missing.count < recipe.ingredients.count else { return nil }
            return Match(recipe: recipe, missing: missing, useFirst: recipe.ingredients.filter { soon.contains(key($0)) })
        }.sorted { ($0.missing.count, -$0.useFirst.count, $0.recipe.minutes, $0.id)
                 < ($1.missing.count, -$1.useFirst.count, $1.recipe.minutes, $1.id) }
    }
}
