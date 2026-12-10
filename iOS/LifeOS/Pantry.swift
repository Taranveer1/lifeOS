import SwiftUI
import UserNotifications
import Vision

struct PantryBatch: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var food: Food?
  var barcode: String?
  var grams: Double?
  var expiry: DateComponents?
  var dateLabel = "Best before"
  var alertDays: Int?
  var alertUpdatedAt: Date?
  func alertDate(quiet: ReminderSettings, calendar: Calendar = .current) -> Date? {
    guard let days = alertDays, let expiryDate,
      let day = calendar.date(byAdding: .day, value: -days, to: expiryDate),
      var date = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
    else { return nil }
    if let added = alertUpdatedAt, date <= added {
      date = Date(timeIntervalSince1970: (floor(added.timeIntervalSince1970 / 60) + 2) * 60)
    }
    if !quiet.permits(date) {
      var next = calendar.date(bySettingHour: quiet.quietEnd, minute: 0, second: 0, of: date)!
      if next < date { next = calendar.date(byAdding: .day, value: 1, to: next)! }
      date = next
    }
    guard calendar.startOfDay(for: date) <= expiryDate else { return nil }
    return date
  }
  var expiryDate: Date? { expiry.flatMap { Calendar.current.date(from: $0) } }
  func daysLeft(at date: Date = .now) -> Int? {
    expiryDate.flatMap {
      Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date), to: $0)
        .day
    }
  }
  var dateText: String {
    guard let days = daysLeft(), let date = expiryDate else { return "No date recorded" }
    return "\(dateLabel) \(date.formatted(date:.abbreviated,time:.omitted)) · "
      + (days < 0 ? "\(abs(days))d past" : days == 0 ? "today" : "in \(days)d")
  }
}
extension Journal {
  func consume(_ batchID: UUID, grams: Double, meal: Meal) -> Bool {
    consume(batchID, quantity: grams, asServings: false, meal: meal)
  }

  func consume(_ batchID: UUID, quantity amount: Double, asServings: Bool, meal: Meal) -> Bool {
    guard let index = data.pantry?.firstIndex(where: { $0.id == batchID }),
      let batch = data.pantry?[index],
      let food = batch.food?.withCatalogServing, amount.isFinite, amount > 0
    else { return false }
    let grams: Double
    if asServings {
      guard let serving = food.packageServing, amount <= 10000,
            serving.grams != nil || batch.grams == nil else { return false }
      grams = amount * (serving.grams ?? 0)
    } else {
      guard food.kcal100 != nil, amount >= 0.001 else { return false }
      grams = amount
    }
    guard grams <= min(batch.grams ?? 100000, 100000) else { return false }
    return change { data in
      if let weight = batch.grams {
        if weight - grams < 0.001 {
          data.pantry?.remove(at: index)
        } else {
          data.pantry?[index].grams = weight - grams
        }
      }
      data.entries.append(Entry(date: .now, meal: meal, food: food, grams: grams, servingCount: asServings ? amount : nil))
      data.rememberFood(food, restoring: false)
    }
  }
}
struct PantryView: View {
  @EnvironmentObject var journal: Journal
  @Environment(\.dismiss) var dismiss
  @State var edit: PantryBatch?
  @State private var filter = ""
  @State private var query = ""
  @State private var adding = false
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          let batches = (journal.data.pantry ?? []).sorted {
            ($0.expiryDate ?? .distantFuture, $0.name) < ($1.expiryDate ?? .distantFuture, $1.name)
          }
          Button("Add pantry food", systemImage: "plus") { adding = true }.buttonStyle(
            SolidButton())
          Picker("Show", selection: $filter) {
            Text("All").tag("")
            Text("Next 7 days").tag("soon")
            Text("Past date").tag("past")
          }.pickerStyle(.segmented)
          let visible = batches.filter { item in
            let days = item.daysLeft()
            return (query.isEmpty || item.name.localizedCaseInsensitiveContains(query))
              && (filter.isEmpty
                || (filter == "soon"
                  ? days.map { (0...7).contains($0) } == true : days.map { $0 < 0 } == true))
          }
          ForEach(visible) { item in
            Button {
              edit = item
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                HStack {
                  Text(item.name).font(.headline)
                  Spacer()
                  if let g = item.grams { Text("\(g.amount) g").monospacedDigit() }
                }
                Label(item.dateText, systemImage: "calendar").font(.caption)
                if let n = item.alertDays {
                  Text(n == 0 ? "Reminder on label date" : "Reminder \(n)d before").font(.caption)
                    .foregroundStyle(Ink.muted)
                }
              }.panel()
            }.buttonStyle(.plain)
          }
          if visible.isEmpty {
            ContentUnavailableView(
              batches.isEmpty ? "Your pantry is empty" : "No matching batches",
              systemImage: "cabinet",
              description: Text(
                batches.isEmpty
                  ? "Add the food and the date printed on its package."
                  : "Try another filter or search."))
          }
        }.pageStyle()
      }.background(Ink.paper).navigationTitle("Pantry").searchable(
        text: $query, prompt: "Find a pantry food"
      )
      .toolbar { Button("Done") { dismiss() } }
      .sheet(isPresented: $adding) { BatchEditor(batch: nil) }
      .sheet(item: $edit) { BatchEditor(batch: $0) }
    }
  }
}
struct BatchEditor: View {
  @EnvironmentObject var journal: Journal
  @Environment(\.dismiss) var dismiss
  let batch: PantryBatch?
  @State private var name: String
  @State private var food: Food?
  @State private var barcode: String
  @State private var weight: String
  @State private var dated: Bool
  @State private var expiry: Date
  @State private var kind: String
  @State private var alert: Int
  @State private var dateCamera = false
  @State private var suggestions: [Date] = []
  @FocusState private var typing: Bool
  @State private var portion = ""
  @State private var logServings = false
  @State private var labelMass = ""
  @State private var kcal = ""
  @State private var meal = Meal.current
  @State private var scanning = false
  @State private var manual = false
  @State private var busy = false
  @State private var removing = false
  @State private var message: String?
  init(batch: PantryBatch?) {
    self.batch = batch
    let label = batch?.food?.withCatalogServing.packageServing
    let canUseServing = label != nil && (label?.grams != nil || batch?.grams == nil)
    _logServings = State(initialValue: canUseServing)
    _portion = State(initialValue: canUseServing ? "1" : "")
    _name = State(initialValue: batch?.name ?? "")
    _food = State(initialValue: batch?.food?.withCatalogServing)
    _weight = State(initialValue: batch?.grams?.formatted(.number.grouping(.never)) ?? "")
    _barcode = State(initialValue: batch?.barcode ?? "")
    _dated = State(initialValue: batch?.expiry != nil)
    _expiry = State(
      initialValue: batch?.expiryDate ?? Calendar.current.date(byAdding: .day, value: 7, to: .now)!)
    _kind = State(initialValue: batch?.dateLabel ?? "Best before")
    _alert = State(initialValue: batch?.alertDays ?? -1)
  }
  func amount(_ input: String) -> Double? { try? Double(input, format: .number, lenient: false) }
  var product: Food? {
    if let food { return food }
    guard let value = amount(kcal), (0...100000).contains(value) else { return nil }
    let size = amount(labelMass)
    guard labelMass.isEmpty || size.map({ (0.001...100000).contains($0) && value / $0 <= 10 }) == true else { return nil }
    return Food(
      id: "pantry-" + (batch?.id.uuidString ?? UUID().uuidString), name: name, kcal100: size.map { value / $0 * 100 },
      source: "Your label", packageServing: PackageServing(calories: value, grams: size))
  }
  var body: some View {
    NavigationStack {
      Form {
        Section("Food") {
          TextField("Food name", text: $name).focused($typing)
          Button("Scan package barcode", systemImage: "barcode.viewfinder") { scanning = true }
          if manual || !barcode.isEmpty {
            TextField("UPC or EAN", text: $barcode).keyboardType(.numberPad).focused($typing)
            Button("Look up product") { Task { await lookup() } }
          }
          if let food {
            Text("\(food.name) · \(food.nutritionSummary)")
            Button("Change food match") { self.food = nil }
          } else if name.count >= 2 {
            ForEach(Catalog.search(name, recent: journal.data.library).prefix(3)) { f in
              Button(f.name) {
                name = f.name
                food = f
              }
            }
            TextField("Label calories per serving (optional)", text: $kcal).keyboardType(.decimalPad)
              .focused($typing)
          }
          if food == nil && !kcal.isEmpty { TextField("Printed grams per serving (optional)", text: $labelMass).keyboardType(.decimalPad) }
          TextField("Total grams in this batch (optional)", text: $weight).keyboardType(.decimalPad)
            .focused($typing)
        }
        Section("Package date") {
          Button("Read printed date", systemImage: "text.viewfinder") {
            Task {
              typing = false
              if let problem = await FoodCamera.accessProblem() {
                message = problem
              } else {
                dateCamera = true
              }
            }
          }
          ForEach(suggestions, id: \.self) { date in
            Button("Use \(date.formatted(date:.long,time:.omitted))") {
              expiry = date
              dated = true
              suggestions = []
              message = nil
            }
          }
          Toggle("Record a label date", isOn: $dated)
          if dated {
            Picker("Label", selection: $kind) {
              Text("Best before").tag("Best before")
              Text("Use by").tag("Use by")
              Text("Expires").tag("Expires")
            }
            DatePicker(kind, selection: $expiry, displayedComponents: .date)
            Picker("Remind me", selection: $alert) {
              Text("Off").tag(-1)
              Text("On the date").tag(0)
              ForEach([1, 3, 7], id: \.self) { Text("\($0) days before").tag($0) }
            }
          }
        }
        if let batch, let savedFood = batch.food?.withCatalogServing {
          Section("Log from saved batch") {
            if savedFood.packageServing != nil && savedFood.kcal100 != nil && (savedFood.packageServing?.grams != nil || batch.grams == nil) {
              Picker("Portion unit", selection: $logServings) {
                Text("Servings").tag(true)
                Text("Grams").tag(false)
              }.pickerStyle(.segmented).onChange(of: logServings) { _, serving in portion = serving ? "1" : "" }
            }
            TextField(logServings ? "Number of servings" : "Portion in grams", text: $portion).keyboardType(.decimalPad).focused($typing)
            Picker("Meal", selection: $meal) {
              ForEach(Meal.allCases, id: \.self) { Text($0.rawValue) }
            }
            Button("Log portion & use stock") {
              guard let quantity = amount(portion), journal.consume(batch.id, quantity: quantity, asServings: logServings, meal: meal) else {
                message = "Enter a portion within the available stock."
                return
              }
              dismiss()
            }.disabled(
              amount(portion).map { $0 <= 0 || (logServings ? $0 * (savedFood.packageServing?.grams ?? 0) : $0) > min(batch.grams ?? 100000, 100000) }
                ?? true)
          }
        }
        if batch != nil { Button("Remove batch", role: .destructive) { removing = true } }
        if busy { ProgressView() }
        if let message { Text(message) }
      }.navigationTitle(batch == nil ? "Add pantry food" : "Pantry batch")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { typing = false }.accessibilityIdentifier("pantry-keyboard-done")
          }
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") { Task { await save() } }.disabled(
              busy || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }.confirmationDialog("Remove this batch from your pantry?", isPresented: $removing) {
          Button("Remove batch", role: .destructive) {
            if journal.change({ data in data.pantry?.removeAll { $0.id == batch?.id } }) {
              dismiss()
            }
          }
        }
    }.fullScreenCover(isPresented: $dateCamera) {
      FoodCamera { image in
        dateCamera = false
        if let image {
          Task {
            busy = true
            defer { busy = false }
            do {
              let result = try await Scanner.inspect(image)
              suggestions = Self.labelDates(result.text)
              message =
                suggestions.isEmpty
                ? "Enter the date printed on the package."
                : "Choose the date beside the expiry or best-before label."
            } catch { message = "The date could not be read. Enter the printed date." }
          }
        }
      }.ignoresSafeArea()
    }
    .sheet(isPresented: $scanning) {
      BarcodeScannerPage { code in
        scanning = false
        barcode = code
        Task { await lookup() }
      } manual: {
        scanning = false
        manual = true
      } close: {
        scanning = false
      }
    }
  }
  static func labelDates(_ lines: [String]) -> [Date] {
    let pattern =
      #"(?i)\b(?:\d{4}[-/]\d{1,2}[-/]\d{1,2}|\d{1,2}[\s-]+[a-z]{3,9}[\s,-]+\d{4}|[a-z]{3,9}[\s-]+\d{1,2},?\s+\d{4})\b"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let text = lines.joined(separator: " ")
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.isLenient = false
    var dates = Set<Date>()
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      guard let r = Range(match.range, in: text) else { continue }
      let value = String(text[r]).replacingOccurrences(of: ",", with: "").replacingOccurrences(
        of: "-", with: " "
      ).replacingOccurrences(of: "/", with: " ")
      for format in ["yyyy M d", "d MMM yyyy", "d MMMM yyyy", "MMM d yyyy", "MMMM d yyyy"] {
        formatter.dateFormat = format
        if let date = formatter.date(from: value),
          (2000...2100).contains(Calendar.current.component(.year, from: date))
        {
          dates.insert(date)
          break
        }
      }
    }
    return dates.sorted()
  }
  private func lookup() async {
    guard !busy else { return }
    guard
      let code = Scanner.isProductCode(barcode)
        ? barcode : Scanner.productCode(barcode, symbology: .upce)
    else {
      message = "Check the digits under the barcode."
      return
    }
    busy = true
    defer { busy = false }
    do {
      let match: Food
      if let cached = journal.data.library.first(where: { $0.id == "off-" + code }) {
        match = cached
      } else {
        match = try await Scanner.product(code)
      }
      food = match
      name = match.name
      message = nil
    } catch { message = "Product details unavailable. Enter its name to save this batch." }
  }
  private func save() async {
    guard !busy else { return }
    let g = amount(weight)
    if !weight.isEmpty && !(g.map { (0.001...1_000_000).contains($0) } ?? false) {
      message = "Enter a positive batch weight."
      return
    }
    if g != nil, let product, product.kcal100 == nil && product.packageServing?.grams == nil {
      message = "To track stock by weight, include the printed grams per serving or leave the batch weight empty."
      return
    }
    if !kcal.isEmpty && product == nil {
      message = "Check the calories and serving size from the label."
      return
    }
    busy = true
    defer { busy = false }
    if dated && alert >= 0 {
      guard
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [
          .alert, .sound,
        ])) == true
      else {
        message = "Enable notification access in Settings or select Off to save without an alert."
        return
      }
    }
    let item = PantryBatch(
      id: batch?.id ?? UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      food: product, barcode: barcode.isEmpty ? nil : barcode, grams: g,
      expiry: dated ? Calendar.current.dateComponents([.year, .month, .day], from: expiry) : nil,
      dateLabel: kind, alertDays: dated && alert >= 0 ? alert : nil,
      alertUpdatedAt: (batch?.expiryDate == Calendar.current.startOfDay(for: expiry)
        && batch?.alertDays == alert) ? batch?.alertUpdatedAt : .now)
    if journal.change({ data in
      var items = data.pantry ?? []
      items.removeAll { $0.id == item.id }
      items.append(item)
      data.pantry = items
    }) {
      dismiss()
    }
  }
}
