import SwiftUI

struct NutrientGoalsView: View {
    @EnvironmentObject private var planner: Planner
    @Binding var day: Date?
    let now: Date
    let edit: (Item, NutrientGroup) -> Void
    @SceneStorage("nutrition.goals.period") private var period = NutritionPeriod.day

    var body: some View {
        let date = day ?? now
        let key = FoodDate.key(date)
        let range = period.days(containing: date)
        let entries = planner.nutritionRecords.filter { item in
            !item.deleted && item.foodEntry.map { range.contains($0.day) } == true
        }.sorted { ($0.foodEntry?.day ?? "", $0.created) > ($1.foodEntry?.day ?? "", $1.created) }
        let portions = entries.compactMap(\.foodEntry)
        let goals = planner.nutrientGoalsRecord
        let targets = goals.nutrientGoals ?? [:]
        let reported = Set(portions.flatMap { $0.nutrients.keys })
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Period", selection: $period) {
                    ForEach(NutritionPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                DatePicker("Day", selection: Binding(get: { date }, set: { day = $0 }), displayedComponents: .date)
                    .labelsHidden().accessibilityLabel("Food log date")
                if key != FoodDate.key(now) { Button("Today") { day = nil }.buttonStyle(.link) }

            }
            if period == .week, let start = FoodDate.parse(range.lowerBound), let end = FoodDate.parse(range.upperBound) {
                Text(start.formatted(.dateTime.month(.abbreviated).day()) + " – " + end.formatted(.dateTime.month(.abbreviated).day().year()) + " · " + String(Set(portions.map(\.day)).count) + " of 7 days logged")
                    .font(.caption).foregroundStyle(muted)
            }
            HStack {
                Text("Macronutrients").font(.headline)
                Spacer()
                Button(targets.isEmpty ? "Set targets…" : "Edit targets") { edit(goals, .macros) }.buttonStyle(.borderless)
            }
            let macros = Nutrient.all.filter { $0.group == .macros && (targets[$0.id] != nil || reported.contains($0.id)) }
            if macros.isEmpty {
                Text("Choose daily targets for energy, protein, carbs or fat.").font(.callout).foregroundStyle(muted)
            }
            ForEach(macros) { nutrient in
                nutrientRow(nutrient, target: targets[nutrient.id], entries: portions)
            }
            Divider()
            HStack {
                Text("Micronutrients").font(.headline)
                Spacer()
                Menu("Set targets") {
                    Button("Minerals · Calcium, iron and more…") { edit(goals, .minerals) }
                    Button("Vitamins…") { edit(goals, .vitamins) }
                }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Set micronutrient targets")
            }
            ForEach([NutrientGroup.minerals, .vitamins], id: \.self) { group in
                Text(group.rawValue).font(.caption.weight(.semibold)).foregroundStyle(muted)
                let featured = ["calcium", "iron", "magnesium", "vitamin-d"]
                let visible = Nutrient.all.filter { $0.group == group && (featured.contains($0.id) || targets[$0.id] != nil || reported.contains($0.id)) }
                ForEach(visible) { nutrient in
                    nutrientRow(nutrient, target: targets[nutrient.id], entries: portions)
                }
            }
            Divider()
            Text("Food log").font(.headline)
            if entries.isEmpty { Text(period == .day ? "Log a portion to see this day’s intake." : "No food logged this week.").font(.callout).foregroundStyle(muted) }
            ForEach(entries) { item in
                if let portion = item.foodEntry {
                    Button { edit(item, .macros) } label: {
                        HStack {
                            Image(systemName: "fork.knife").foregroundStyle(muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).lineLimit(1)
                                if period == .week, let date = FoodDate.parse(portion.day) {
                                    Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())).font(.caption).foregroundStyle(muted)
                                }
                            }
                            Spacer()
                            Text(Nutrient.display(portion.quantity) + " " + (portion.basis == .servings && portion.quantity == 1 ? "serving" : portion.basis.rawValue))
                                .font(.caption).foregroundStyle(muted)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(muted)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Edit food entry")
                }
            }
        }.padding(.vertical, 4)
    }
    private func nutrientRow(_ nutrient: Nutrient, target: NutrientTarget?, entries: [FoodEntry]) -> some View {
        let total = IntakeTotal(nutrient, entries: entries)
        let known = total.known > 0
        let logged = known ? Nutrient.display(total.amount) : "—"
        let weeklyLimit = period == .week && target?.limit == true
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(nutrient.name).font(.system(size: 14, weight: .medium))
                Spacer()
                if let target, !weeklyLimit {
                    let amount = target.amount * (period == .week ? 7 : 1)
                    Text(logged + " / " + Nutrient.display(amount) + " " + nutrient.unit + (target.limit ? " limit" : ""))
                } else {
                    Text(logged + " " + nutrient.unit)
                }
            }.font(.caption).monospacedDigit()
            if let target {
                if weeklyLimit {
                    let exceeded = total.byDay.values.filter { $0 > target.amount }.count
                    Text("Daily limit " + Nutrient.display(target.amount) + " " + nutrient.unit + (known ? " · \(exceeded) of \(total.byDay.count) reported days over" : ""))
                        .font(.caption).foregroundStyle(exceeded > 0 ? .orange : muted)
                } else {
                    ProgressView(value: min(total.amount / target.amount / (period == .week ? 7 : 1), 1))
                        .progressViewStyle(.linear).tint(target.limit && total.amount > target.amount ? .orange : coral)
                }
            }
            if total.known < entries.count {
                Text("Reported for \(total.known) of \(entries.count) food entries").font(.caption2).foregroundStyle(muted)
            }
        }
    }

}

private enum NutrientInput {
    static func field(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...15)))
    }
    static func value(_ input: String, name: String) throws -> Double? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        guard normalized.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
              let value = Double(normalized), value.isFinite else {
            throw PlannerError.message("Enter a nonnegative number for " + name + ".")
        }
        return value
    }
}

struct NutrientEditor: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    let record: Item
    @State private var name: String
    @State private var date: Date
    @State private var quantity: String
    @State private var basis: FoodEntry.Basis
    @State private var fields: [String: String]
    @State private var limits: Set<String>
    @State private var section = NutrientGroup.macros
    @State private var issue = ""
    @State private var status = ""
    @State private var removing = false
    @State private var selectedBatch: UUID?
    @State private var fetch: Task<Void, Never>?
    @State private var fetching = false

    init(record: Item, initialGroup: NutrientGroup = .macros) {
        _section = State(initialValue: initialGroup)
        self.record = record
        let portion = record.foodEntry
        _selectedBatch = State(initialValue: portion?.pantryBatchID)
        _name = State(initialValue: record.title)
        _date = State(initialValue: portion.flatMap { FoodDate.parse($0.day) } ?? .now)
        _quantity = State(initialValue: NutrientInput.field(portion?.quantity ?? 1))
        _basis = State(initialValue: portion?.basis ?? .servings)
        let amounts = record.nutrientGoals?.mapValues(\.amount) ?? portion?.nutrients ?? [:]
        _fields = State(initialValue: amounts.mapValues(NutrientInput.field))
        _limits = State(initialValue: Set((record.nutrientGoals ?? [:]).filter { $0.value.limit }.keys))
    }

    private var isGoals: Bool { record.nutrientGoals != nil }
    private var pantry: [Item] {
        planner.nutritionRecords.filter { !$0.deleted && $0.grocery != nil }.sorted { ($0.title, $0.id.uuidString) < ($1.title, $1.id.uuidString) }
    }
    var body: some View {
        PlannerEditorSheet(title: isGoals ? "Daily nutrient targets" : record.revision == 0 ? "Log food" : "Edit food entry",
                          icon: isGoals ? "target" : "fork.knife") {
            if isGoals {
                Text("Enter a daily target or upper limit. Leave a nutrient blank to skip it. These targets apply to every day.")
                    .font(.callout).foregroundStyle(muted)
            } else {
                foodFields
            }
            Picker("Nutrients", selection: $section) {
                ForEach(NutrientGroup.allCases, id: \.self) { group in Text(group.rawValue).tag(group) }
            }.pickerStyle(.segmented).labelsHidden()
            if !isGoals {
                Text(basis == .servings ? "Label amounts per serving. Leave unlisted values blank." : "Label amounts per 100 " + basis.rawValue + ". Leave unlisted values blank.")
                    .font(.caption).foregroundStyle(muted)
            }
            ForEach(Nutrient.all.filter { $0.group == section }) { nutrient in
                HStack(spacing: 8) {
                    Text(nutrient.name)
                    Spacer()
                    TextField("—", text: Binding(get: { fields[nutrient.id] ?? "" }, set: { fields[nutrient.id] = $0 }))
                        .multilineTextAlignment(.trailing).frame(width: 76).accessibilityLabel(nutrient.name + " in " + nutrient.unit)
                    Text(nutrient.unit).font(.caption).foregroundStyle(muted).frame(width: 28, alignment: .leading)
                    if isGoals {
                        Picker("Type for " + nutrient.name, selection: Binding(get: { limits.contains(nutrient.id) }, set: { limit in
                            if limit { limits.insert(nutrient.id) } else { limits.remove(nutrient.id) }
                        })) { Text("Target").tag(false); Text("Limit").tag(true) }.labelsHidden().frame(width: 85)
                    }
                }
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        } actions: {
            if !isGoals && record.revision > 0 { Button("Remove", role: .destructive) { removing = true } }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(isGoals ? "Save targets" : "Save food") { save() }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(fetching || (!isGoals && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }.plannerSheetSize(width: 490, height: 555)
            .onDisappear { fetch?.cancel() }
            .confirmationDialog("Remove this food entry?", isPresented: $removing) {
                Button("Remove entry", role: .destructive) { persistRemoval() }
            }
    }

    @ViewBuilder private var foodFields: some View {
        TextField("Food or meal name", text: $name).textFieldStyle(.plain).font(.system(size: 24, weight: .semibold))
        if record.revision == 0 && !pantry.isEmpty {
            Menu("Use a pantry label…") {
                ForEach(pantry) { item in
                    Button(item.title + (item.grocery?.packageSize.map { " · " + $0 } ?? "")) { useBatch(item) }
                }
            }
            if let id = selectedBatch, let batch = pantry.first(where: { $0.id == id })?.grocery,
               (batch.nutrientsPerHundred ?? [:]).isEmpty, let code = try? GroceryBarcode.parse(batch.barcode) {
                Button(fetching ? "Fetching label…" : "Fetch barcode nutrition") { fetchLabel(code.lookupCode) }.disabled(fetching)
            }
        }
        if !status.isEmpty { Text(status).font(.caption).foregroundStyle(muted) }
        DatePicker("Log date", selection: $date, displayedComponents: .date)
        HStack {
            Text("Amount eaten")
            TextField("Quantity", text: $quantity).frame(width: 70).accessibilityIdentifier("portion-amount")
            Picker("Portion unit", selection: $basis) {
                ForEach(FoodEntry.Basis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().fixedSize()
        }
    }

    private func useBatch(_ item: Item) {
        guard let batch = item.grocery else { return }
        fetch?.cancel()
        fetching = false
        selectedBatch = item.id
        issue = ""
        name = item.title
        let portion = batch.portion(on: date, batchID: item.id)
        let values = portion.nutrients
        fields = values.mapValues(NutrientInput.field)
        quantity = NutrientInput.field(portion.quantity)
        basis = portion.basis
        status = values.isEmpty ? "Enter the amounts from the package label." : "Check whether the label is per 100 g or 100 ml and enter the portion eaten."
    }

    private func fetchLabel(_ code: String) {
        fetching = true
        fetch = Task {
            do {
                let result = try await GroceryProduct.load(code)
                guard !Task.isCancelled else { return }
                if result.nutrientsPerHundred.isEmpty {
                    status = "No nutrient amounts reported. Enter them from the package."
                } else {
                    fields = result.nutrientsPerHundred.mapValues(NutrientInput.field)
                    quantity = "100"
                    basis = pantry.first { $0.id == selectedBatch }?.grocery?.labelBasis ?? .grams
                    status = "Check whether the label is per 100 g or 100 ml and enter the portion eaten."
                }
            } catch {
                guard !Task.isCancelled else { return }
                status = "Label unavailable. You can enter the package values manually."
            }
            fetching = false
        }
    }

    private func save() {
        do {
            var values: [String: Double] = [:]
            for nutrient in Nutrient.all {
                if let value = try NutrientInput.value(fields[nutrient.id] ?? "", name: nutrient.name) {
                    values[nutrient.id] = value
                }
            }
            var next = record
            if isGoals {
                next.nutrientGoals = values.reduce(into: [:]) { result, pair in
                    result[pair.key] = NutrientTarget(amount: pair.value, limit: limits.contains(pair.key))
                }
            } else {
                next.title = name
                guard let eaten = try NutrientInput.value(quantity, name: "amount eaten") else { throw PlannerError.message("Enter the amount eaten.") }
                next.foodEntry = FoodEntry(day: FoodDate.key(date), quantity: eaten, basis: basis,
                                          nutrients: values, pantryBatchID: selectedBatch)
            }
            try planner.saveNutrition(next)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
    private func persistRemoval() {
        do {
            var next = record
            next.deleted = true
            try planner.saveNutrition(next)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
