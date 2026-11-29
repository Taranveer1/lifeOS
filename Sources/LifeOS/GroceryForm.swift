import SwiftUI
import Vision
import UniformTypeIdentifiers

enum PackageDateReader {
    static func candidates(in lines: [String]) -> [String] {
        let patterns = [
            (#"\b[0-9]{4}-[0-9]{2}-[0-9]{2}\b"#, ["yyyy-MM-dd"]),
            (#"\b[0-9]{1,2}[ -][A-Za-z]{3,9}[ -][0-9]{4}\b"#, ["d MMM yyyy","d MMMM yyyy"]),
            (#"\b[A-Za-z]{3,9} [0-9]{1,2},? [0-9]{4}\b"#, ["MMM d yyyy","MMMM d yyyy"])
        ]
        var dates = Set<String>()
        for line in lines {
            for (pattern, formats) in patterns {
                guard let regex = try? NSRegularExpression(pattern:pattern) else { continue }
                for match in regex.matches(in:line,range:NSRange(line.startIndex...,in:line)) {
                    guard let range = Range(match.range,in:line) else { continue }
                    let raw = String(line[range]).replacingOccurrences(of:",",with:"")
                    if formats == ["yyyy-MM-dd"] {
                        if FoodDate.parse(raw) != nil { dates.insert(raw) }
                        continue
                    }
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier:"en_US_POSIX")
                    formatter.isLenient = false
                    for format in formats {
                        formatter.dateFormat = format
                        if let date = formatter.date(from:raw.replacingOccurrences(of:"-",with:" ")) { dates.insert(FoodDate.key(date)); break }
                    }
                }
            }
        }
        return dates.sorted()
    }
    static func read(_ url: URL) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(url:url).perform([request])
        return candidates(in:(request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }
}

struct GroceryForm: View {
    let record: Item
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @State private var batchID: UUID
    @State private var batch: PantryBatch
    @State private var name: String
    @State private var rawCode: String
    @State private var camera = false
    @State private var looking = false
    @State private var reading = false
    @State private var dates: [String] = []
    @State private var status = ""
    @State private var issue = ""
    @State private var removing = false
    @State private var lookup: Task<Void,Never>?
    init(record:Item) {
        self.record = record
        let batch = record.grocery ?? PantryBatch()
        _batchID = State(initialValue: record.id)
        _batch = State(initialValue:batch)
        _name = State(initialValue:record.title)
        _rawCode = State(initialValue:batch.barcode)
    }
    var body: some View {
        PlannerEditorSheet(title: record.revision == 0 ? "Add groceries" : "Edit pantry batch", icon: "basket") {
            TextField("Product name",text:$name)
                .textFieldStyle(.plain).font(.system(size:24, weight:.semibold))
                .onSubmit { if batch.ingredient.isEmpty { batch.ingredient = MealIdea.guessIngredient(name) } }
            if record.revision == 0 {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Product barcode", systemImage: "barcode.viewfinder").font(.headline)
                    HStack {
                        TextField("Scan or enter the number",text:$rawCode).onSubmit { parseInput() }
                        Button("Look up") { parseInput() }.disabled(rawCode.isEmpty || looking)
                    }
                    HStack {
                        Button(camera ? "Close camera" : "Scan with camera") { camera.toggle() }
                        Button("Scan barcode photo…") { selectPhoto(forDate:false) }
                        if looking || reading { ProgressView().controlSize(.small) }
                    }
                    if camera {
                        GroceryCamera(scanned:{ scanned in
                            guard camera else { return }
                            camera = false; accept(scanned)
                        }, failed:{ error in
                            guard camera else { return }
                            camera = false; issue = error
                        }).frame(height:145).clipShape(RoundedRectangle(cornerRadius:8))
                    }
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(muted) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(soft, in: RoundedRectangle(cornerRadius: 12))
            }
            Text("Batch details").font(.headline)
            Picker("Recipe ingredient",selection:$batch.ingredient) {
                Text("Other / unassigned").tag("")
                ForEach(MealIdea.staples,id:\.self) { Text($0).tag($0) }
            }
            LabeledContent("Quantity remaining") {
                TextField("Amount",value:$batch.amount,format:.number).frame(width:65)
                Picker("Unit",selection:$batch.unit) {
                    ForEach(["packages","pieces","g","kg","ml","L","oz","lb"],id:\.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize()
            }
            Picker("Storage",selection:$batch.location) {
                ForEach(["Pantry","Fridge","Freezer"],id:\.self) { Text($0).tag($0) }
            }
            if let size = batch.packageSize, !size.isEmpty { LabeledContent("Package size",value:size) }
            if let nutrition = batch.labelNutrition { Text(nutrition).font(.caption) }
            if !batch.barcode.isEmpty {
                LabeledContent("Barcode", value:batch.barcode)
                Link("Product directory · Open Food Facts (ODbL)",destination:URL(string:"https://world.openfoodfacts.org/product/" + batch.barcode)!).font(.caption)
            }
            Divider()
            Text("Printed package date").font(.headline)
            Toggle("Record a date",isOn:Binding(get:{ batch.packageDate != nil },set:{ batch.packageDate = $0 ? FoodDate.key(.now) : nil }))
            if batch.packageDate != nil {
                Picker("Label",selection:$batch.dateLabel) { Text("Use by").tag("Use by"); Text("Best before").tag("Best before") }
                DatePicker("Printed date",selection:Binding(get:{ batch.packageDate.flatMap(FoodDate.parse) ?? .now },set:{ batch.packageDate = FoodDate.key($0) }),displayedComponents:.date)
            }
            Button("Read printed date from photo…") { selectPhoto(forDate:true) }.disabled(reading)
            if !dates.isEmpty {
                Text("Choose the date printed next to the use-by or best-before label.").font(.caption)
                ForEach(dates,id:\.self) { date in Button(date) { batch.packageDate = date; dates = [] } }
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(.orange).font(.callout).padding(.horizontal) }
        } actions: {
            if record.revision > 0 { Button("Remove batch",role:.destructive) { removing = true } }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            if record.revision == 0 {
                Button("Save & add another") { save(another:true) }
                    .disabled(looking || reading || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            Button("Save batch") { save() }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(looking || reading || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.plannerSheetSize(width: 505, height: 615)
        .onDisappear { lookup?.cancel() }
        .confirmationDialog("Remove this batch?",isPresented:$removing) { Button("Remove batch",role:.destructive) { save(remove:true) } }
    }
    private func parseInput() {
        do { accept(try GroceryBarcode.parse(rawCode)) } catch { issue = error.localizedDescription }
    }
    private func accept(_ code:GroceryBarcode) {
        lookup?.cancel()
        rawCode = code.code
        batch = PantryBatch(barcode:code.code, packageDate:code.packageDate, dateLabel:code.dateLabel)
        dates = []
        issue = ""
        name = ""
        let key = String(repeating:"0",count:14-code.code.count) + code.code
        let cached = planner.nutritionRecords.filter {
            guard let prior = $0.grocery, !prior.barcode.isEmpty, prior.barcode.count <= 14 else { return false }
            return !$0.deleted && String(repeating:"0",count:14-prior.barcode.count) + prior.barcode == key
        }.max { $0.modified < $1.modified }
        if let cached, let old = cached.grocery {
            name = cached.title
            batch.ingredient = old.ingredient
            batch.packageSize = old.packageSize
            batch.nutrientsPerHundred = old.nutrientsPerHundred
            batch.labelNutrition = old.labelNutrition
            batch.location = old.location
            looking = false
            status = "Matched a previous purchase. Check this package’s date."
            return
        }
        looking = true
        status = "Looking up the product…"
        lookup = Task {
            do {
                let product = try await GroceryProduct.load(code.lookupCode)
                guard !Task.isCancelled else { return }
                if name.isEmpty { name = product.name }
                batch.packageSize = product.size
                batch.nutrientsPerHundred = product.nutrientsPerHundred
                batch.labelNutrition = product.nutrition
                batch.ingredient = MealIdea.guessIngredient(name)
                status = "Found in Open Food Facts. Check the package details."
            } catch {
                guard !Task.isCancelled else { return }
                status = "Lookup unavailable or product unlisted. Enter the name from the package."
            }
            looking = false
        }
    }
    private func selectPhoto(forDate:Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        camera = false
        reading = true
        issue = ""
        Task {
            defer { reading = false }
            do {
                if forDate {
                    dates = try await Task.detached { try PackageDateReader.read(url) }.value
                    if dates.isEmpty { issue = "No unambiguous date found. Enter the printed date manually." }
                } else {
                    let code = try await Task.detached { try GroceryBarcode.detect(in:VNImageRequestHandler(url:url)) }.value
                    accept(code)
                }
            } catch { issue = error.localizedDescription }
        }
    }
    private func save(remove:Bool = false, another:Bool = false) {
        do {
            var next = record
            next.id = batchID
            next.title = name
            var savedBatch = batch
            if record.revision == 0 { try savedBatch.applyEnteredBarcode(rawCode) }
            if savedBatch.ingredient.isEmpty { savedBatch.ingredient = MealIdea.guessIngredient(name) }
            next.grocery = savedBatch
            next.deleted = remove
            try planner.saveNutrition(next)
            if another {
                batchID = UUID()
                batch = PantryBatch()
                name = ""
                rawCode = ""
                status = "Batch saved. Scan the next package."
                issue = ""
                dates = []
            } else { dismiss() }
        } catch { issue = error.localizedDescription }
    }
}
