import PhotosUI
import SwiftUI
import Vision

struct OrderLine: Identifiable, Codable {
  var id = UUID()
  var name = ""
  var quantity = 1
  var calories = ""
  var source = "Entered"
  var menuFood: Food?
  var value: Double? {
    Double(calories).flatMap { $0.isFinite && (0...10000).contains($0) ? $0 : nil }
  }
}

struct SavedOrder: Identifiable, Codable {
  var id = UUID()
  var restaurant: String
  var lines: [OrderLine]
}

enum RestaurantCatalog {
  private struct DunkinRow: Decodable {
    let name: String
    let size: String
    let category: String
    let calories: Double
    let protein: Double?
    let carbs: Double?
    let fat: Double?
    let nutrients: [String: Double]
  }

  static func words(_ text: String) -> [String] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
      .filter { $0 != "’" && $0 != "'" }
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
  }

  private static func id(_ brand: String, _ name: String) -> String {
    "menu-" + words(brand + " " + name).joined(separator: "-")
  }

  private static let items: [(food: Food, words: Set<String>)] = {
    var items: [(Food, Set<String>)] = OrderReader.menus.keys.sorted().filter { $0 != "Dunkin’" }.flatMap { brand in
      (OrderReader.menus[brand] ?? [:]).sorted { $0.key < $1.key }.map { name, calories in
        let food = Food(id: id(brand, name), name: name, source: brand + " · U.S. menu",
                        packageServing: PackageServing(calories: Double(calories)), brand: brand)
        return (food, Set(words(brand + " " + name)))
      }
    }
    if let url = Bundle.main.url(forResource: "DunkinMenu", withExtension: "json"),
       let data = try? Data(contentsOf: url), let rows = try? JSONDecoder().decode([DunkinRow].self, from: data) {
      items += rows.map { row in
        let extra = Dictionary(uniqueKeysWithValues: row.nutrients.compactMap { key, value in
          Nutrient(rawValue: key).map { ($0, value) }
        })
        let serving = PackageServing(calories: row.calories, description: row.size, protein: row.protein,
                                     carbs: row.carbs, fat: row.fat, micronutrients: extra)
        let food = Food(id: id("Dunkin’", row.name + " " + row.size), name: row.name,
                        source: "Dunkin’ · U.S. menu", packageServing: serving, brand: "Dunkin’")
        let category = words(row.category)
        let coffee = ["latte", "brew", "espresso", "cappuccino", "macchiato", "americano"].contains(where: category.contains)
        return (food, Set(words("Dunkin’ " + row.name + " " + row.size) + category + (coffee ? ["coffee"] : [])))
      }
    }
    return items.sorted { ($0.0.name.count, $0.0.name, $0.0.id) < ($1.0.name.count, $1.0.name, $1.0.id) }
  }()

  static func search(_ query: String, limit: Int? = nil) -> [Food] {
    let terms = words(query)
    let matches = items.lazy.filter { item in terms.allSatisfy { term in item.words.contains { $0.hasPrefix(term) } } }
    return matches.prefix(limit ?? items.count).map(\.food)
  }

  static func match(_ entered: String, restaurant: String) -> Food? {
    let query = words(entered)
    let brand = words(restaurant)
    guard !brand.isEmpty else { return nil }
    return items.first { item in
      guard item.food.brand.map(words) == brand else { return false }
      let name = words(item.food.name)
      if name == query { return true }
      guard let divider = item.food.name.range(of: " - ", options: .backwards) else { return false }
      return words(String(item.food.name[divider.upperBound...])) + words(String(item.food.name[..<divider.lowerBound])) == query
    }?.food
  }
}

enum OrderReader {
  static let menus = [
    "Taco Bell": [
      "Crunchy Taco": 170, "Crunchy Taco Supreme": 190, "Soft Taco": 180, "Soft Taco Supreme": 200,
      "Spicy Potato Soft Taco": 240, "Chalupa Supreme": 350,
    ],
    "Dunkin’": [
      "Glazed Donut": 240, "Hash Browns": 110, "French Cruller": 230, "Double Chocolate Donut": 380,
      "Coffee Roll": 390, "Maple Frosted Donut": 260, "Strawberry Frosted Donut": 260,
      "Glazed Blueberry Donut": 350, "Small Vanilla Creme Cold Brew": 150,
      "Medium Vanilla Creme Cold Brew": 190, "Large Vanilla Creme Cold Brew": 280,
    ],
    "Chipotle": [
      "Chicken": 180, "White Rice": 210, "Brown Rice": 210, "Black Beans": 130, "Pinto Beans": 130,
      "Cheese": 110, "Guacamole": 230, "Fajita Vegetables": 20, "Steak": 150, "Carnitas": 210,
      "Sofritas": 150, "Roasted Chili-Corn Salsa": 80, "Sour Cream": 110,
    ],
  ]
  static let nutritionSources = [
    "Dunkin’": "https://www.dunkindonuts.com/nutrition/",
    "Chipotle": "https://www.chipotle.com/nutrition-calculator",
    "Taco Bell": "https://www.tacobell.com/nutrition/calculator",
  ]
  static func merchant(in text: String) -> String? {
    menus.keys.first { text.localizedCaseInsensitiveContains(String($0.prefix(6))) }
  }
  static func parse(_ text: String, restaurant: String) -> [OrderLine] {
    let menu = menus[restaurant] ?? [:]
    var rows = [OrderLine]()
    func normalized(_ name: String) -> String {
      name.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    // Receipts commonly list bowl ingredients on a single comma-separated line.
    let lines = text.components(separatedBy: .newlines).flatMap { line in
      restaurant == "Chipotle" ? line.components(separatedBy: ", ") : [line]
    }
    for raw in lines {
      var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard name.rangeOfCharacter(from: .letters) != nil,
        normalized(name) != normalized(restaurant),
        name.range(
          of:
            #"(?i)^(order\s*(#|no\.|number|summary|details)|subtotal|total\b|payment|tax\b|tip\b|pickup|pick up|receipt|thank you|delivery|visa|mastercard|amount paid|balance)"#,
          options: .regularExpression) == nil
      else { continue }
      name = name.replacingOccurrences(
        of: #"\s*\$\d+(\.\d{2})?"#, with: "", options: .regularExpression)
      if let previous = rows.indices.last,
        name.firstMatch(of: /^(?i:no |extra |add |sub |substitute |light |without |with )/) != nil
      {
        rows[previous].name += " · " + name
        rows[previous].calories = ""
        rows[previous].source = "Customized order"
        rows[previous].menuFood = nil
        continue
      }
      var row = OrderLine()
      if let match = name.firstMatch(of: /^(\d{1,2})(?:\s*[x×]\s*|\s+)(.+)$/) {
        row.quantity = max(1, Int(match.1) ?? 1)
        name = String(match.2)
      } else if let match = name.firstMatch(of: /(?i)^(.+?)\s+[x×]\s*(\d{1,2})$/) {
        row.quantity = max(1, Int(match.2) ?? 1)
        name = String(match.1)
      }
      if let match = name.firstMatch(of: /(?i)\s*[-·(]?\s*(\d{1,4})\s*(?:kcal|calories|cal)\b\)?/) {
        row.calories = String(match.1)
        row.source = "Order text · verify per serving"
        name.removeSubrange(match.range)
      } else if let food = RestaurantCatalog.match(name, restaurant: restaurant), let serving = food.packageServing {
        row.calories = String(serving.calories)
        row.source = "Standard US menu serving"
        row.menuFood = food
      } else if let entry = menu.first(where: { normalized(name) == normalized($0.key) }) {
        row.calories = String(entry.value)
        row.source = "Standard US menu serving"
      }
      row.name = name.trimmingCharacters(in: .whitespaces)
      if !row.name.isEmpty { rows.append(row) }
    }
    return rows
  }

  static func text(in data: Data) async throws -> String {
    try await Task.detached(priority: .userInitiated) {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      try VNImageRequestHandler(data: data).perform([request])
      return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
        separator: "\n")
    }.value
  }
}

struct RestaurantOrderView: View {
  @EnvironmentObject var journal: Journal
  @Environment(\.dismiss) var dismiss
  var date: Date
  var editing: Entry? = nil
  @State private var restaurant = ""
  @State private var text = ""
  @State private var rows: [OrderLine] = []
  @State private var image: PhotosPickerItem?
  @State private var meal = Meal.current
  @State private var message = ""
  @State private var reading = false
  @State private var showingMenu = false
  var body: some View {
    NavigationStack {
      Form {
        if editing == nil {
          Section("Order") {
            TextField("Restaurant", text: $restaurant)
            PhotosPicker(selection: $image, matching: .images) {
              Label("Import order screenshot", systemImage: "photo")
            }
            if reading { ProgressView("Reading order") }
            TextField("Type or paste one item per line", text: $text, axis: .vertical).lineLimit(
              2...10)
            Button("Review order") { review() }.disabled(text.isEmpty)
            Button("Browse restaurant items") { showingMenu = true }
            if let saved = journal.data.orders, !saved.isEmpty {
              Menu("Repeat saved order") {
                ForEach(saved) { order in
                  Button(order.restaurant + " · " + (order.lines.first?.name ?? "")) {
                    restaurant = order.restaurant
                    rows = order.lines
                  }
                }
              }
            }
          }
        }
        Section("Review servings") {
          if let link = OrderReader.nutritionSources[restaurant], let url = URL(string: link) {
            Link("Check restaurant nutrition", destination: url)
          }
          ForEach($rows) { $row in
            VStack(alignment: .leading) {
              TextField("Item and customizations", text: $row.name).onChange(of: row.name) { _, _ in
                if row.source == "Standard US menu serving" {
                  row.calories = ""
                  row.source = "Customized order"
                  row.menuFood = nil
                }
              }
              Stepper("Quantity · \(row.quantity)", value: $row.quantity, in: 1...99)
              TextField("Calories per serving", text: $row.calories).keyboardType(.decimalPad)
              Text(
                row.calories.isEmpty
                  ? "Nutrition unknown · excluded from calorie total" : row.source
              ).font(.caption).foregroundStyle(.secondary)
            }
          }.onDelete { rows.remove(atOffsets: $0) }
          if editing == nil { Button("Add item") { rows.append(OrderLine()) } }
          Picker("Meal", selection: $meal) {
            ForEach(Meal.allCases, id: \.self) { Text($0.rawValue) }
          }
          if !rows.isEmpty {
            Text(
              "\(rows.reduce(0) { $0 + ($1.value ?? 0) * Double($1.quantity) }.whole) calories\(rows.contains { $0.value == nil } ? " · partial total" : "")"
            )
          }
        }
        if !message.isEmpty { Text(message) }
        if let editing {
          Button("Delete entry", role: .destructive) {
            if journal.change({ $0.entries.removeAll { $0.id == editing.id } }) { dismiss() }
          }
        }
      }.navigationTitle("Restaurant meal").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }.disabled(
            reading || rows.isEmpty
              || rows.contains {
                $0.name.trimmingCharacters(in: .whitespaces).isEmpty
                  || (!$0.calories.isEmpty && $0.value == nil)
              })
        }
      }
    }.sheet(isPresented: $showingMenu) {
      RestaurantMenuPicker(initialQuery: restaurant) { food in
        guard let label = food.packageServing, let brand = food.brand else { return }
        restaurant = brand
        rows.append(OrderLine(name: food.name, calories: String(label.calories),
                              source: "Standard US menu serving", menuFood: food))
        showingMenu = false
      }
    }.task(id: image) {
      guard let image else { return }
      reading = true
      defer { reading = false }
      do {
        guard let bytes = try await image.loadTransferable(type: Data.self) else {
          throw ScanError.unreadable
        }
        let recognized = try await OrderReader.text(in: bytes)
        try Task.checkCancellation()
        text = recognized
        review()
      } catch {
        if !Task.isCancelled { message = "Couldn’t read this order. Type the items below." }
      }
    }.onAppear {
      guard let editing, let portion = editing.serving else { return }
      rows = [
        OrderLine(
          name: editing.food.name, quantity: portion.quantity,
          calories: portion.calories.map { String($0) } ?? "",
          source: editing.food.packageServing == nil ? editing.food.source : "Standard US menu serving",
          menuFood: editing.food.packageServing == nil ? nil : editing.food)
      ]
      restaurant = portion.restaurant ?? ""
      meal = editing.meal
    }
  }
  private func review() {
    restaurant = OrderReader.merchant(in: text + "\n" + restaurant) ?? restaurant
    rows = OrderReader.parse(text, restaurant: restaurant)
    message =
      rows.isEmpty
      ? "No items found. Add an item manually."
      : "Check quantities, sizes, and extras before saving."
  }
  private func save() {
    let entries = rows.map { row in
      let menuFood = row.menuFood.flatMap { food in food.packageServing?.calories == row.value ? food : nil }
      return Entry(
        id: editing?.id ?? UUID(), date: date, meal: meal,
        food: menuFood ?? Food(id: editing?.food.id ?? UUID().uuidString, name: row.name, kcal100: 0, source: row.source),
        grams: 0,
        serving: Serving(
          quantity: row.quantity, calories: row.value,
          restaurant: restaurant.isEmpty ? nil : restaurant))
    }
    if journal.change({ state in
      if let editing { state.entries.removeAll { $0.id == editing.id } }
      state.entries.append(contentsOf: entries)
      if editing == nil {
        for entry in entries where entry.food.packageServing != nil { state.rememberFood(entry.food, restoring: true) }
      }
      if editing == nil {
        var orders = state.orders ?? []
        let brand = restaurant.isEmpty ? "Custom meal" : restaurant
        orders.removeAll { $0.restaurant == brand && $0.lines.map(\.name) == rows.map(\.name) }
        orders.insert(SavedOrder(restaurant: brand, lines: rows), at: 0)
        state.orders = Array(orders.prefix(50))
      }
    }) {
      dismiss()
    }
  }
}

private struct RestaurantMenuPicker: View {
  @Environment(\.dismiss) private var dismiss
  @State var query: String
  let choose: (Food) -> Void

  init(initialQuery: String, choose: @escaping (Food) -> Void) {
    _query = State(initialValue: initialQuery)
    self.choose = choose
  }

  var body: some View {
    NavigationStack {
      let matches = RestaurantCatalog.search(query)
      List(matches) { food in
        Button { choose(food) } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(food.name)
            Text("\(food.source) · \(food.nutritionSummary)").font(.caption).foregroundStyle(.secondary)
          }
        }.accessibilityElement(children: .combine)
      }
      .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
      .navigationTitle("Restaurant menu")
      .searchable(text: $query, prompt: "Restaurant or menu item")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    }
  }
}
