import SwiftUI
import PhotosUI

struct FoodSheet: View {
    @EnvironmentObject private var journal: Journal
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    var date: Date
    var editing: Entry?
    @State private var scanning: Bool
    @State private var closeAfterScanner: Bool
    @State private var pendingCode: String?
    @State private var started = false
    @State private var query = ""
    @State private var searchRequest: ProductSearch?
    @State private var packagedMatches: [PackagedMatch] = []
    @State private var searchingProducts = false
    @State private var productSearchNotice: String?
    @State private var selected: Food?
    @State private var metricAmount = ""
    @State private var meal = Meal.current
    @State private var custom = false
    @State private var name = ""
    @State private var calories = ""
    @State private var basis = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var unit: PortionUnit = .servings
    @State private var count = "1"
    @State private var printedCalories = ""
    @State private var printedGrams = ""
    @State private var labelBasis: LabelBasis = .serving
    @State private var labelSizeUnit: PortionUnit = .grams
    @State private var servingDescription = ""
    @State private var scan: ScanResult?
    @State private var notice: String?
    @State private var busy = false
    @State private var showCamera = false
    @State private var photo: PhotosPickerItem?
    @State private var barcode = ""
    @State private var enterBarcode = false
    @State private var unmatchedCode: String?
    @State private var scannedProductName: String?
    @State private var labelCode: String?
    @State private var remove = false
    @State private var recipe = false
    private enum Field: Hashable { case search, grams, servings, name, calories, basis, barcode, protein, carbs, fat }
    private enum LabelBasis: String, CaseIterable { case serving = "Per serving", grams = "Per 100 g", milliliters = "Per 100 mL" }
    private struct ProductSearch: Equatable { let id = UUID(); let term: String }
    @FocusState private var focus: Field?

    init(date: Date, editing: Entry? = nil, scanBarcode: Bool = false, initialMeal: Meal? = nil, initialFood: Food? = nil) {
        _scanning = State(initialValue: scanBarcode)
        _closeAfterScanner = State(initialValue: scanBarcode)
        self.date = date
        self.editing = editing
        let food = editing?.food.withCatalogServing ?? initialFood?.withCatalogServing
        _selected = State(initialValue: food)
        _metricAmount = State(initialValue: editing.flatMap { $0.portionUnit == .servings ? nil : Self.portionText($0.portionAmount) } ?? "")
        _unit = State(initialValue: editing?.portionUnit ?? (food?.packageServing == nil ? food?.metricUnits.first ?? .servings : .servings))
        _count = State(initialValue: editing?.servingCount?.formatted(.number.grouping(.never)) ?? "1")
        _meal = State(initialValue: editing?.meal ?? initialMeal ?? .current)
    }
    private func number(_ value: String) -> Double? {
        guard !value.isEmpty, let n = try? Double(value, format: .number, lenient: false), n.isFinite else { return nil }
        return n
    }
    private static func portionText(_ quantity: Double) -> String {
        quantity.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
    }
    private var portion: Double? { number(metricAmount).flatMap { (0.001...100000).contains($0) ? $0 : nil } }
    private var customFood: Food? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let c = number(calories), (0...100000).contains(c) else { return nil }
        let size = labelBasis == .serving ? number(basis) : 100
        if labelBasis == .serving && !basis.isEmpty && size == nil { return nil }
        if let size, !(0.001...100000).contains(size) { return nil }
        let g = labelBasis == .grams || (labelBasis == .serving && labelSizeUnit == .grams) ? size : nil
        let ml = labelBasis == .milliliters || (labelBasis == .serving && labelSizeUnit == .milliliters) ? size : nil
        if let g, c > 10 * g { return nil }
        guard [protein,carbs,fat].allSatisfy({ $0.isEmpty || number($0).map { (0...(g ?? 100000)).contains($0) } == true }) else { return nil }
        func macro(_ text: String, size: Double?) -> Double? { size.flatMap { amount in number(text).map { $0 / amount * 100 } } }
        let description = servingDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = labelBasis == .serving ? PackageServing(calories: c, grams: g, description: description.isEmpty ? nil : description,
            protein: number(protein), carbs: number(carbs), fat: number(fat), milliliters: ml) : nil
        let volume = ml.map { amount in
            VolumeNutrition(calories: c / amount * 100, protein: macro(protein, size: amount),
                            carbs: macro(carbs, size: amount), fat: macro(fat, size: amount))
        }
        return Food(id: labelCode.map { "off-" + $0 } ?? "custom-\(UUID())", name: trimmed, kcal100: g.map { c / $0 * 100 }, source: "Your label",
                    protein: macro(protein, size: g), carbs: macro(carbs, size: g), fat: macro(fat, size: g), packageServing: label, volume100: volume)
    }

    private func draft(_ food: Food) -> Entry? {
        if unit != .servings {
            guard food.metricUnits.contains(unit), let portion else { return nil }
            return Entry(id: editing?.id ?? UUID(), date: date, meal: meal, food: food,
                         grams: unit == .grams ? portion : 0, milliliters: unit == .milliliters ? portion : nil)
        }
        guard let quantity = number(count), (0.001...10000).contains(quantity) else { return nil }
        var product = food
        if product.packageServing == nil {
            let size = number(printedGrams)
            guard printedGrams.isEmpty || size.map({ (0.001...100000).contains($0) }) == true else { return nil }
            let basisCalories = food.kcal100 ?? food.volume100?.calories
            let calories = printedCalories.isEmpty ? size.flatMap { amount in basisCalories.map { $0 * amount / 100 } } : number(printedCalories)
            guard let calories, (0...100000).contains(calories) else { return nil }
            product.packageServing = PackageServing(calories: calories, grams: food.kcal100 == nil ? nil : size,
                                                      milliliters: food.kcal100 == nil ? size : nil)
        }
        let weight = (product.packageServing?.grams ?? 0) * quantity
        let volume = (product.packageServing?.milliliters ?? 0) * quantity
        guard weight <= 100000, volume <= 100000 else { return nil }
        return Entry(id: editing?.id ?? UUID(), date: date, meal: meal, food: product, grams: weight, servingCount: quantity)

    }

    var body: some View {
        Group {
            if scanning {
                BarcodeScannerPage { code in
                    scannedProductName = nil
                    barcode = code
                    enterBarcode = true
                    scanning = false
                    pendingCode = code
                } manual: {
                    scanning = false
                    enterBarcode = true
                    focus = .barcode
                } close: {
                    if closeAfterScanner { dismiss() } else { scanning = false }
                }
            } else {
                journalForm
            }
        }
        .task(id: pendingCode) {
            guard let code = pendingCode else { return }
            await lookup(code)
            pendingCode = nil
        }
        .task(id: searchRequest) {
            guard let request = searchRequest else { return }
            searchingProducts = true
            packagedMatches = []
            productSearchNotice = nil
            defer { if searchRequest == request { searchingProducts = false } }
            do {
                let matches = try await Scanner.productMatches(request.term)
                if !Task.isCancelled { packagedMatches = matches }
            } catch {
                if !Task.isCancelled { productSearchNotice = "Packaged food search is unavailable. You can still use local results or enter the label." }
            }
        }
        .onChange(of: query) { _, _ in
            searchRequest = nil
            packagedMatches = []
            searchingProducts = false
            productSearchNotice = nil
        }
    }

    private var journalForm: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    if let food = selected { portionView(food) }
                    else if custom { labelForm }
                    else { searchView }
                }.pageStyle()
            }.scrollDismissesKeyboard(.interactively)
            .background(Ink.paper).foregroundStyle(Ink.text)
            .task {
                guard !started else { return }
                started = true
                if selected == nil && !enterBarcode { focus = .search }
            }
            .navigationTitle(selected != nil ? "Nutrition" : custom ? "Food label" : "Log food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if let food = selected {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(editing == nil ? "Add to diary" : "Save changes") {
                            guard let entry = draft(food) else { return }
                            if journal.save(entry) { dismiss() }
                        }
                        .accessibilityValue(draft(food).map { "\($0.energy.whole) calories" } ?? "")
                        .disabled(draft(food) == nil)
                    }
                } else if custom {
                    ToolbarItem(placement: .topBarTrailing) { Button("Back", action: returnToSearch) }
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } }
            }
            .sheet(isPresented: $recipe) {
                RecipeBuilder { food in recipe = false; choose(food); focus = .grams }
            }
            .fullScreenCover(isPresented: $showCamera) {
                FoodCamera { image in
                    showCamera = false
                    if let image { Task { await inspect(image) } }
                }.ignoresSafeArea()
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    busy = true
                    defer { busy = false; photo = nil }
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await inspect(image)
                    } else { notice = "This photo could not be loaded. Try another image." }
                }
            }
            .confirmationDialog("Remove this food from your diary?", isPresented: $remove, titleVisibility: .visible) {
                Button("Remove food", role: .destructive) {
                    if journal.change({ $0.entries.removeAll { $0.id == editing?.id } }) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var searchView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(focus == .search ? Ink.signal : Ink.muted)
                    .accessibilityHidden(true)
                TextField("Search foods or ingredients", text: $query)
                    .focused($focus, equals: .search).autocorrectionDisabled()
                    .submitLabel(.search).onSubmit(submitSearch)
                if !query.isEmpty {
                    Button { query = ""; focus = .search } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Ink.muted).frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 14).padding(.trailing, query.isEmpty ? 14 : 2)
            .frame(minHeight: 50)
            .background(Ink.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(focus == .search ? Ink.signal : Ink.line, lineWidth: focus == .search ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Button { focus = nil; closeAfterScanner = false; scanning = true } label: {
                    captureLabel("Scan", icon: "barcode.viewfinder")
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    captureLabel("Photos", icon: "photo")
                }
                Menu {
                    Button("Photograph a label or food") { Task { await camera() } }
                    Button("Enter a label") { startLabel() }
                    Button("Enter barcode") { enterBarcode = true; focus = .barcode }
                    Button("Build a recipe") { focus = nil; recipe = true }
                } label: { captureLabel("More", icon: "ellipsis") }
                .accessibilityLabel("More options")
            }.buttonStyle(.plain).disabled(busy)
        }
        if busy { ProgressView("Reading food…").font(.subheadline) }
        if let notice { Text(notice).font(.subheadline).foregroundStyle(Ink.muted).panel() }
        if let scan, !scan.suggestions.isEmpty {
            Kicker("Possible photo matches")
            ScrollView(.horizontal) {
                HStack { ForEach(scan.suggestions, id: \.self) { term in
                    Button(term.capitalized) { query = term }.buttonStyle(.bordered)
                } }
            }.scrollIndicators(.hidden)
        }
        if let c = scan?.calories {
            Button { reviewLabel(c, scan: scan) } label: {
                Label("Review label · \(c.amount) calories", systemImage: "text.viewfinder")
            }.buttonStyle(.bordered)
        }
        if let unmatchedCode {
            Button("Enter the label for this barcode", systemImage: "barcode") {
                startLabel()
                labelCode = unmatchedCode
                if let scannedProductName { name = scannedProductName }
            }
        }
        if enterBarcode {
            HStack {
                TextField("UPC or EAN", text: $barcode).keyboardType(.numberPad).focused($focus, equals: .barcode)
                let code = Scanner.isProductCode(barcode) ? barcode : Scanner.productCode(barcode, symbology: .upce)
                Button("Look up") { focus = nil; scannedProductName = nil; pendingCode = code }.disabled(busy || code == nil)
            }.panel()
        }
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button("Search packaged foods", systemImage: "magnifyingglass", action: submitSearch)
                .frame(minHeight: 44).disabled(searchingProducts || busy)
        }
        let results = Catalog.search(query, recent: journal.data.library, includeRestaurants: true)
        if searchingProducts { ProgressView("Searching packaged foods…") }
        if let productSearchNotice { Text(productSearchNotice).font(.footnote).foregroundStyle(Ink.muted) }
        if searchRequest != nil && !searchingProducts && productSearchNotice == nil {
            let savedBarcodes = Set(results.filter { $0.id.hasPrefix("off-") }.map { $0.id.dropFirst(4).drop(while: { $0 == "0" }) })
            let matches = packagedMatches.filter { !savedBarcodes.contains($0.code.drop(while: { $0 == "0" })) }
            if matches.isEmpty {
                Text("No additional packaged matches.").font(.footnote).foregroundStyle(Ink.muted)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Kicker("Packaged foods").foregroundStyle(Ink.muted).accessibilityAddTraits(.isHeader)
                    ForEach(matches) { match in
                        Divider()
                        Button {
                            scannedProductName = match.name
                            pendingCode = match.code
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(match.name).font(.body.weight(.medium))
                                Text([match.brand, "Open Food Facts"].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Ink.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 11).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(busy)
                    }
                }
            }
        }
        if results.isEmpty && packagedMatches.isEmpty && !searchingProducts {
            VStack(alignment: .leading, spacing: 6) {
                Text(searchRequest == nil ? "No local matches" : "No matching foods").font(.headline)
                Text("Try another name or enter your food from its label.")
                    .font(.subheadline).foregroundStyle(Ink.muted)
                Button("Enter a label", action: startLabel).frame(minHeight: 44)
            }.panel()
        } else if !results.isEmpty {
            LazyVStack(alignment: .leading, spacing: 0) {
                Kicker(query.isEmpty ? "Recent & staple foods" : "Matching foods")
                    .foregroundStyle(Ink.muted).padding(.bottom, 9).accessibilityAddTraits(.isHeader)
                ForEach(results) { food in
                    Divider()
                    Button { choose(food) } label: {
                        resultRow(food)
                    }.buttonStyle(.plain).disabled(busy)
                }
            }
        }
    }

    private func submitSearch() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        focus = nil
        searchRequest = ProductSearch(term: term)
    }

    private func captureLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Ink.raised, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
    }

    private func resultRow(_ food: Food) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(food.name).font(.body.weight(.medium))
                Text(food.source == "Open Food Facts" ? [food.brand, "Packaged · Open Food Facts"].compactMap { $0 }.joined(separator: " · ") : food.source)
                    .font(.caption).foregroundStyle(Ink.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                if let calories = food.packageServing?.calories ?? food.kcal100 ?? food.volume100?.calories {
                    Text("\(calories.amount) calories").font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text(food.packageServing != nil ? "per serving" : food.kcal100 != nil ? "per 100 g" : "per 100 mL")
                        .font(.caption2).foregroundStyle(Ink.muted)
                }
            }.fixedSize(horizontal: true, vertical: false)
        }
        .multilineTextAlignment(.leading).padding(.vertical, 11).contentShape(Rectangle())
    }

    private func startLabel() {
        labelCode = nil
        labelBasis = .serving
        labelSizeUnit = .grams
        servingDescription = ""
        name = query
        calories = ""
        basis = ""
        protein = ""
        carbs = ""
        fat = ""
        custom = true
        focus = .name
    }
    @ViewBuilder private var labelForm: some View {
        Picker("Label values", selection: $labelBasis) {
            ForEach(LabelBasis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        VStack(spacing: 15) {
            TextField("Food name", text: $name).focused($focus, equals: .name)
            Divider()
            numberField("Calories " + labelBasis.rawValue.lowercased(), "", $calories, .calories)
            if labelBasis == .serving {
                Divider()
                TextField("Serving size (e.g. 2 cookies)", text: $servingDescription)
                DisclosureGroup("Printed serving amount") {
                    Picker("Measure", selection: $labelSizeUnit) {
                        Text("Grams").tag(PortionUnit.grams)
                        Text("Milliliters").tag(PortionUnit.milliliters)
                    }.pickerStyle(.segmented)
                    numberField("\(labelSizeUnit.rawValue) per serving", labelSizeUnit.symbol, $basis, .basis)
                }
            }
            DisclosureGroup("Macros " + labelBasis.rawValue.lowercased()) {
                numberField("Protein", "g", $protein, .protein)
                numberField("Carbohydrates", "g", $carbs, .carbs)
                numberField("Fat", "g", $fat, .fat)
            }
        }.panel()
        if let lines = scan?.text, !lines.isEmpty {
            DisclosureGroup("Read scanned text") { Text(lines.joined(separator: "\n")).font(.footnote).frame(maxWidth: .infinity, alignment: .leading) }.panel()
        }
        Button("Use this food") {
            if let food = customFood { custom = false; choose(food) }
        }.buttonStyle(SolidButton()).disabled(customFood == nil).opacity(customFood == nil ? 0.55 : 1)
    }
    @ViewBuilder private func portionView(_ food: Food) -> some View {
        let current = draft(food)
        let preview = current ?? referencePortion(food)
        VStack(alignment: .leading, spacing: 6) {
            if food.source == "Open Food Facts" {
                Link(destination: URL(string: "https://world.openfoodfacts.org/product/\(food.id.dropFirst(4))")!) {
                    Label("Open Food Facts", systemImage: "arrow.up.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(Ink.signal)
                }
                if let brand = food.brand { Text(brand).font(.caption).foregroundStyle(Ink.muted) }
            } else if let brand = food.brand, let link = OrderReader.nutritionSources[brand], let url = URL(string: link) {
                Link(food.source, destination: url).font(.caption.weight(.semibold)).foregroundStyle(Ink.signal)
            } else { Kicker(food.source).foregroundStyle(Ink.muted) }
            Text(food.name).font(.system(.title, design: .serif).weight(.medium))
                .accessibilityAddTraits(.isHeader)
            Text(food.nutritionSummary).font(.subheadline).foregroundStyle(Ink.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
        nutritionPanel(preview, label: current?.portionLabel ?? preview.map { "Per 100 \($0.portionUnit.symbol)" })
        if !food.metricUnits.isEmpty {
            let picker = Picker("Portion unit", selection: Binding(get: { unit }, set: { changeUnit(to: $0, food: food) })) {
                ForEach([PortionUnit.servings] + food.metricUnits, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) }
            else { picker.pickerStyle(.segmented) }
        }
        if unit != .servings { metricPanel(food) } else {
            VStack(alignment: .leading, spacing: 12) {
                numberField("Number of servings", "", $count, .servings)
                if let description = food.packageServing?.description, !description.isEmpty {
                    Text("One serving · " + description).font(.subheadline).foregroundStyle(Ink.muted)
                } else if let g = food.packageServing?.grams {
                    Text("One serving · \(g.amount) g").font(.subheadline).foregroundStyle(Ink.muted)
                } else if let ml = food.packageServing?.milliliters {
                    Text("One serving · \(ml.amount) mL").font(.subheadline).foregroundStyle(Ink.muted)
                }
                HStack {
                    ForEach([0.5, 1.0, 2.0], id: \.self) { n in
                        Button(n == 0.5 ? "½" : n.whole) { count = n.formatted(); focus = nil }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(number(count) == n ? Ink.raised : Ink.paper, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel("\(n.formatted()) " + (n == 1 ? "serving" : "servings"))
                    }
                }
                if food.packageServing == nil {
                    Text("Set one serving from the package label.").font(.subheadline)
                    numberField("Calories per serving", "", $printedCalories, .calories)
                    if let metric = food.metricUnits.first {
                        DisclosureGroup("Use printed \(metric.rawValue.lowercased()) per serving") {
                            numberField("\(metric.rawValue) per serving", metric.symbol, $printedGrams, .basis)
                        }
                    }
                }
            }.panel()
        }
        nutritionDetails(preview)
        VStack(alignment: .leading, spacing: 8) {
            Kicker("Meal").foregroundStyle(Ink.muted).accessibilityHidden(true)
            let picker = Picker("Meal", selection: $meal) {
                ForEach(Meal.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if typeSize.isAccessibilitySize {
                picker.pickerStyle(.menu)
            } else {
                picker.pickerStyle(.segmented)
            }
        }
        if editing != nil {
            Button("Remove entry", role: .destructive) { remove = true }.frame(minHeight: 44)
        } else {
            Button("Choose another food", action: returnToSearch).frame(minHeight: 44)
        }
    }

    private func referencePortion(_ food: Food) -> Entry? {
        let basis = unit == .servings ? food.metricUnits.first : unit
        guard let basis, food.metricUnits.contains(basis) else { return nil }
        return Entry(date: date, meal: meal, food: food, grams: basis == .grams ? 100 : 0,
                     milliliters: basis == .milliliters ? 100 : nil)
    }

    private func nutritionPanel(_ nutrientEntry: Entry?, label: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let nutrientEntry, let label {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                layout {
                    Text("\(nutrientEntry.energy.whole) calories").font(.title2.weight(.semibold)).monospacedDigit()
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    Text(label).font(.subheadline).foregroundStyle(Ink.muted)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    nutritionRow("Protein", nutrientEntry.nutrient(\.protein), unit: "g")
                    nutritionRow("Carbs", nutrientEntry.nutrient(\.carbs), unit: "g")
                    nutritionRow("Fat", nutrientEntry.nutrient(\.fat), unit: "g")
                }
            } else {
                Text("Enter a portion to see its nutrition.").font(.subheadline).foregroundStyle(Ink.muted)
            }
        }.panel()
    }

    @ViewBuilder private func nutritionDetails(_ entry: Entry?) -> some View {
        if let entry {
            let other = Nutrient.labelDetails.compactMap { nutrient in entry.micronutrient(nutrient).map { (nutrient, $0) } }
            let micros = Nutrient.allCases.filter { !Nutrient.labelDetails.contains($0) }
                .compactMap { nutrient in entry.micronutrient(nutrient).map { (nutrient, $0) } }
            VStack(alignment: .leading, spacing: 10) {
                if !other.isEmpty {
                    Kicker("More nutrition").foregroundStyle(Ink.muted)
                    nutrientRows(other)
                    Divider()
                }
                Kicker("Vitamins and minerals").foregroundStyle(Ink.muted)
                if micros.isEmpty { Text("Unavailable for this food").font(.subheadline).foregroundStyle(Ink.muted) }
                else { nutrientRows(micros) }
            }.panel()
        }
    }

    private func nutrientRows(_ amounts: [(Nutrient, Double)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(amounts, id: \.0) { nutrient, value in
                nutritionRow(nutrient.title, value, unit: nutrient.unit)
            }
        }
    }

    private func nutritionRow(_ title: String, _ value: Double?, unit: String) -> some View {
        GridRow {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(value.map { $0.formatted(.number.precision(.fractionLength(0...3))) + " " + unit } ?? "Unavailable")
                .monospacedDigit().gridColumnAlignment(.trailing)
        }.font(.subheadline).accessibilityElement(children: .combine)
    }

    private func changeUnit(to next: PortionUnit, food: Food) {
        guard next != unit else { return }
        let previous = unit == .servings ? number(count) : portion
        let converted: Double? = if let previous, let from = food.sizeIn(unit), let to = food.sizeIn(next) {
            previous / from * to
        } else { nil }
        unit = next
        if next == .servings { count = converted.map(Self.portionText) ?? "1" }
        else { metricAmount = converted.map(Self.portionText) ?? "" }
        focus = nil
    }

    private func metricPanel(_ food: Food) -> some View {
        let title = unit == .grams ? "Portion weight" : "Portion volume"
        return VStack(alignment: .leading, spacing: 8) {
            Kicker(title).foregroundStyle(Ink.muted).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0", text: $metricAmount).keyboardType(.decimalPad).focused($focus, equals: .grams)
                    .font(.system(.largeTitle, design: .serif).weight(.medium)).monospacedDigit()
                    .accessibilityLabel(title).accessibilityHint("Amount in \(unit.rawValue.lowercased())")
                Text(unit.symbol).font(.title3).foregroundStyle(Ink.muted).accessibilityHidden(true)
            }.frame(minHeight: 44)
            Rectangle().fill(focus == .grams ? Ink.signal : Ink.line)
                .frame(height: 1).accessibilityHidden(true)
            let last = journal.data.entries.last(where: { $0.food.id == food.id && $0.portionUnit == unit })?.portionAmount
            let labelSize = food.sizeIn(unit)
            let suggestions = [last, labelSize].compactMap { $0 } + (unit == .grams ? [50, 100, 150] : [100, 250, 500])
            let options = suggestions.enumerated().filter { !suggestions.prefix($0.offset).contains($0.element) }.map(\.element).prefix(3)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                ForEach(Array(options), id: \.self) { weight in
                    Button {
                        metricAmount = Self.portionText(weight)
                        focus = nil
                    } label: {
                        Text((weight == last ? "Last · " : weight == labelSize ? "Label · " : "") + "\(weight.amount) \(unit.symbol)")
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(portion == weight ? Ink.paper : Ink.text)
                            .background(portion == weight ? Ink.text : Ink.raised, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityAddTraits(portion == weight ? .isSelected : [])
                }
            }
        }.panel()
    }

    private func returnToSearch() {
        selected = nil
        custom = false
        focus = .search
    }

    private func reviewLabel(_ value: Double, scan: ScanResult?) {
        startLabel()
        let text = scan?.text.joined(separator: " ") ?? ""
        if text.range(of: #"(?i)per\s*100\s*ml\b"#, options: .regularExpression) != nil { labelBasis = .milliliters }
        else if text.range(of: #"(?i)per\s*100\s*g\b"#, options: .regularExpression) != nil { labelBasis = .grams }
        calories = value.formatted(.number.grouping(.never))
        if let ml = scan?.servingMilliliters {
            labelSizeUnit = .milliliters
            basis = Self.portionText(ml)
        } else if let grams = scan?.servingGrams {
            basis = Self.portionText(grams)
        }
        if let line = scan?.text.first(where: { $0.lowercased().hasPrefix("serving size") }) {
            servingDescription = String(line.dropFirst("serving size".count)).trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
        }
    }

    private func choose(_ food: Food) {
        selected = food
        unmatchedCode = nil
        unit = food.packageServing == nil ? food.metricUnits.first ?? .servings : .servings
        count = "1"
        metricAmount = ""
        printedCalories = ""
        printedGrams = ""
        focus = nil
    }
    private func numberField(_ label: String, _ unit: String, _ value: Binding<String>, _ field: Field) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", text: value).keyboardType(.decimalPad).focused($focus, equals: field).multilineTextAlignment(.trailing)
                .accessibilityLabel(label).frame(minWidth: 50, maxWidth: 96)
            Text(unit).foregroundStyle(Ink.muted)
        }
    }
    private func camera() async {
        focus = nil
        if let problem = await FoodCamera.accessProblem() { notice = problem }
        else { showCamera = true }
    }
    private func inspect(_ image: UIImage) async {
        busy = true; notice = nil; scan = nil
        defer { busy = false }
        do {
            let result = try await Scanner.inspect(image)
            scan = result
            if let code = result.barcode { scannedProductName = nil; await lookup(code) }
            else if let value = result.calories {
                reviewLabel(value, scan: result)
            }
            else if let term = result.suggestions.first { query = term; notice = "Choose the closest match." }
            else { notice = "No clear food match. Search the dish or its ingredients below." }
        } catch { notice = error.localizedDescription }
    }
    private func lookup(_ code: String) async {
        unmatchedCode = nil
        busy = true
        focus = nil
        notice = nil
        defer { busy = false }
        let barcode = code.drop(while: { $0 == "0" })
        let cached = journal.data.library.first { $0.id.hasPrefix("off-") && $0.id.dropFirst(4).drop(while: { $0 == "0" }) == barcode }
        if let cached, cached.productNutritionVersion == Scanner.productNutritionVersion || cached.source == "Your label" {
            choose(cached)
            return
        }
        do {
            var food = try await Scanner.product(code)
            if let cached { food.id = cached.id }
            if !Task.isCancelled { choose(food) }
        } catch {
            if !Task.isCancelled {
                if let cached { choose(cached) } else { unmatchedCode = code; notice = error.localizedDescription }
            }
        }
    }
}

private struct RecipePart: Identifiable {
    var id = UUID()
    var food: Food
    var grams: Double
}

private struct RecipeBuilder: View {
    @EnvironmentObject var journal: Journal
    @Environment(\.dismiss) var dismiss
    var use: (Food) -> Void
    @State private var name = ""
    @State private var yield = ""
    @State private var parts: [RecipePart] = []
    @State private var query = ""
    @State private var ingredient: Food?
    @State private var grams = ""

    private func weight(_ s: String) -> Double? {
        guard let n = try? Double(s, format: .number, lenient: false), (0.001...100000).contains(n) else { return nil }
        return n
    }
    private var total: Double { parts.reduce(0) { $0 + $1.food.energy($1.grams) } }
    private var prepared: Food? {
        guard let g = weight(yield), !parts.isEmpty, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              total / g * 100 <= 1000 else { return nil }
        func per100(_ key: KeyPath<Food, Double?>) -> Double? {
            guard parts.allSatisfy({ $0.food[keyPath: key] != nil }) else { return nil }
            return parts.reduce(0) { $0 + ($1.food[keyPath: key] ?? 0) * $1.grams } / g
        }
        return Food(id: "recipe-\(UUID())", name: name, kcal100: total / g * 100, source: "Your recipe", protein: per100(\.protein), carbs: per100(\.carbs), fat: per100(\.fat))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Your batch") {
                    TextField("Recipe name", text: $name)
                    HStack { Text("Finished weight"); TextField("Grams", text: $yield).keyboardType(.decimalPad).multilineTextAlignment(.trailing); Text("g") }
                }
                Section("Ingredients") {
                    ForEach(parts) { part in
                        HStack {
                            VStack(alignment: .leading) { Text(part.food.name); Text("\(part.grams.amount) g · \(part.food.energy(part.grams).whole) calories").font(.caption) }
                            Spacer()
                            Button { parts.removeAll { $0.id == part.id } } label: { Image(systemName: "minus.circle") }.accessibilityLabel("Remove \(part.food.name)")
                        }
                    }
                    if let ingredient {
                        Text(ingredient.name).font(.headline)
                        TextField("Ingredient weight in grams", text: $grams).keyboardType(.decimalPad)
                        Button("Add ingredient") {
                            if let n = weight(grams) {
                                parts.append(RecipePart(food: ingredient, grams: n)); self.ingredient = nil; grams = ""; query = ""
                            }
                        }.disabled(weight(grams) == nil)
                        Button("Choose another ingredient") { self.ingredient = nil }
                    } else {
                        TextField("Find an ingredient", text: $query)
                        ForEach(Array(Catalog.search(query, recent: journal.data.library.filter { $0.kcal100 != nil }).prefix(8))) { f in
                            Button(f.name) { ingredient = f }
                        }
                    }
                }
                Section {
                    LabeledContent("Batch energy", value: "\(total.whole) calories")
                } footer: { Text("Weigh the finished batch without its container. Each portion gets its share of the ingredients’ total calories.") }
            }.scrollContentBackground(.hidden).background(Ink.paper)
            .navigationTitle("Build a recipe").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Weigh a portion") { if let food = prepared { use(food) } }.disabled(prepared == nil)
                }
            }
        }
    }
}
