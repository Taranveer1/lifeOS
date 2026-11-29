import SwiftUI

enum NutritionTab: String, CaseIterable {
    case pantry = "Pantry", meals = "Meals", training = "Training", goals = "Goals"
    var addLabel: String {
        switch self { case .pantry: "Add groceries"; case .meals: "Add recipe"; case .training: "Add workout"; case .goals: "Log food" }
    }
}

struct TrainingNutritionView: View {
    @EnvironmentObject private var planner: Planner
    private var tab: NutritionTab { planner.nutritionTab }
    @State private var draft: Item?
    @State private var editorGroup = NutrientGroup.macros
    @State private var goalsDay: Date?
    @State private var filter = "In stock"
    @State private var query = ""
    @State private var searching = false
    @FocusState private var searchFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                ForEach(NutritionTab.allCases, id: \.self) { section in
                    Button { planner.nutritionTab = section } label: {
                        Text(section.rawValue).font(.callout.weight(tab == section ? .semibold : .regular))
                            .padding(.horizontal, 10).frame(height: 28)
                            .foregroundStyle(tab == section ? coral : muted)
                            .background(tab == section ? coral.opacity(0.1) : .clear, in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == section ? .isSelected : [])
                }
                Spacer(minLength: 2)
                if tab == .pantry {
                    ToolButton(icon: "magnifyingglass", hint: "Find groceries") {
                        searching.toggle()
                        if searching { searchFocus = true } else { query = "" }
                    }
                }
                Button(action: newRecord) {
                    ViewThatFits(in: .horizontal) {
                        Label(tab.addLabel, systemImage: "plus").fixedSize()
                        Image(systemName: "plus")
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(ink)
                    .padding(.horizontal, 9).frame(height: 27).background(soft, in: Capsule())
                }.buttonStyle(.plain).accessibilityLabel(tab.addLabel).help(tab.addLabel)
            }.padding(.horizontal, 20).padding(.bottom, 12)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        switch tab {
                        case .pantry: pantry(on: context.date)
                        case .meals: meals(on: context.date)
                        case .training: training
                        case .goals: NutrientGoalsView(day: $goalsDay, now: context.date, edit: { record, group in editorGroup = group; draft = record })
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 18)
                }
            }
        }.onChange(of: planner.nutritionAddRequest) { newRecord() }
        .sheet(item: $draft) { record in
            if record.grocery != nil { GroceryForm(record: record) }
            else if record.meal != nil { MealForm(record: record) }
            else if record.nutrientGoals != nil || record.foodEntry != nil { NutrientEditor(record: record, initialGroup: editorGroup) }
            else { WorkoutForm(record: record) }
        }
    }

    private var records: [Item] { planner.nutritionRecords.filter { !$0.deleted } }
    private func newRecord() {
        switch tab {
        case .pantry: draft = Item(kind: .note, title: "", grocery: PantryBatch())
        case .meals: draft = Item(kind: .note, title: "", meal: SavedMeal())
        case .goals:
            editorGroup = .macros
            draft = Item(kind: .note, title: "", foodEntry: FoodEntry(day: FoodDate.key(goalsDay ?? .now)))
        case .training: draft = Item(kind: .note, title: "", date: .now, workout: WorkoutSession())
        }
    }
    @ViewBuilder private func pantry(on day: Date) -> some View {
        let batches = records.filter { $0.grocery != nil }
        let stocked = batches.filter { ($0.grocery?.amount ?? 0) > 0 }
        let due = stocked.filter { (0...3).contains($0.grocery?.daysUntilDate(on:day) ?? 4) }
        let past = stocked.filter { ($0.grocery?.daysUntilDate(on:day) ?? 0) < 0 }
        let source = filter == "Due soon" ? due : filter == "Past date" ? past : filter == "Used up" ? batches.filter { $0.grocery?.amount == 0 } : stocked
        let rows = source.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.grocery?.barcode.contains(query) == true }
            .sorted { ($0.grocery?.packageDate ?? "9999", $0.title, $0.id.uuidString) < ($1.grocery?.packageDate ?? "9999", $1.title, $1.id.uuidString) }
        if searching {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(muted)
                TextField("Find groceries", text: $query).textFieldStyle(.plain).focused($searchFocus)
            }.padding(.bottom, 10)
        }
        HStack(spacing: 6) {
            countPill("In stock", count: stocked.count, icon: "shippingbox", color: muted)
            countPill("Due soon", count: due.count, icon: "clock", color: coral)
            countPill("Past date", count: past.count, icon: "calendar", color: past.isEmpty ? muted : .orange)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(11)
            .background(soft.opacity(0.65), in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).stroke(.gray.opacity(0.15)) }
        HStack {
            sectionTitle(filter)
            Spacer()
            Menu {
                Picker("Show groceries", selection: $filter) {
                    ForEach(["In stock", "Due soon", "Past date", "Used up"], id: \.self) { Text($0).tag($0) }
                }
            } label: { Image(systemName: "line.3.horizontal.decrease") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(muted)
                .accessibilityLabel("Filter groceries").help("Filter groceries")
        }.padding(.top, 9)
        if rows.isEmpty { empty(batches.isEmpty ? "Your pantry is empty" : "No matching groceries", batches.isEmpty ? "Scan a package or add produce by name." : "Try another filter or add a grocery.", "basket") }
        ForEach(rows) { row in
            if let batch = row.grocery {
                HStack(spacing: 6) {
                    Button { draft = row } label: {
                        HStack(alignment: .top, spacing: 8) {
                            rowIcon(batch.location == "Fridge" ? "refrigerator" : batch.location == "Freezer" ? "snowflake" : "shippingbox")
                            VStack(alignment: .leading, spacing: 4) {
                                rowTitle(row.title)
                                HStack(spacing: 5) { Text(batch.quantityLabel); TagPill(text: batch.location) }
                                if let date = batch.packageDate.flatMap(FoodDate.parse) {
                                    Text(batch.dateLabel + " " + date.formatted(.dateTime.month(.abbreviated).day().year()))
                                        .foregroundStyle((batch.daysUntilDate(on: day) ?? 4) <= 3 ? coral : muted)
                                } else { Text("No package date") }
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Edit batch")
                    ToolButton(icon: "fork.knife", hint: "Log a portion of " + row.title) {
                        editorGroup = .macros
                        draft = Item(kind: .note, title: row.title, foodEntry: batch.portion(on: day, batchID: row.id))
                    }.accessibilityIdentifier("pantry-log-" + row.id.uuidString)
                    if ["packages", "pieces"].contains(batch.unit), batch.amount >= 1 {
                        ToolButton(icon: "minus", hint: "Use one · " + row.title) {
                            var updated = row
                            updated.grocery?.amount = batch.amount - 1
                            save(updated)
                        }
                    }
                }.font(.system(size: 11)).foregroundStyle(muted).padding(.vertical, 6)
            }
        }
    }
    private func countPill(_ title: String, count: Int, icon: String, color: Color) -> some View {
        Button { filter = title } label: {
            SummaryPill("\(count) " + title.lowercased(), icon: icon, color: color)
        }.buttonStyle(.plain).help(title == "Due soon" ? "Show batches dated within three days" : "Show " + title.lowercased())
    }
    @ViewBuilder private func meals(on day: Date) -> some View {
        let matches = MealIdea.suggestions(records, on: day)
        if matches.isEmpty { empty("Find a meal in your pantry", "Add groceries and choose their recipe ingredients to see suggestions.", "fork.knife") }
        ForEach([true, false], id: \.self) { ready in
            let group = matches.filter { $0.missing.isEmpty == ready }
            if !group.isEmpty {
                sectionTitle(ready ? "Ready to cook" : "Missing ingredients")
                ForEach(group) { match in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(match.recipe.ingredients.joined(separator: " · ")).font(.caption).foregroundStyle(muted)
                            if !match.recipe.instructions.isEmpty { Text(match.recipe.instructions).font(.callout) }
                            if !match.missing.isEmpty {
                                Menu("Add to shopping tasks…") {
                                    ForEach(match.missing, id: \.self) { ingredient in
                                        Button("Buy " + ingredient.lowercased()) { planner.new(.task, title: "Buy " + ingredient.lowercased()) }
                                    }
                                }.menuStyle(.borderlessButton).fixedSize()
                            }
                        }.padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            rowTitle(match.recipe.name)
                            Text("\(match.recipe.minutes) min").font(.caption).foregroundStyle(muted)
                            if !match.useFirst.isEmpty { Text("Use first · " + match.useFirst.joined(separator: ", ")).font(.caption).foregroundStyle(coral) }
                            if !match.missing.isEmpty { Text("Needs " + match.missing.joined(separator: ", ")).font(.caption).foregroundStyle(muted) }
                        }
                    }.padding(.vertical, 5)
                }
            }
        }
        let saved = records.filter { $0.meal != nil }.sorted { $0.title < $1.title }
        if !saved.isEmpty {
            sectionTitle("My recipes")
            ForEach(saved) { recipe in
                Button { draft = recipe } label: { HStack { rowIcon("book"); rowTitle(recipe.title); Spacer() }.contentShape(Rectangle()) }
                    .buttonStyle(.plain).padding(.vertical, 6).accessibilityHint("Edit recipe")
            }
        }
    }
    @ViewBuilder private var training: some View {
        let sessions = records.filter { $0.workout != nil }
        if sessions.isEmpty { empty("Your training log", "Plan a session or log a workout you’ve finished.", "figure.run") }
        ForEach([false, true], id: \.self) { completed in
            let rows = sessions.filter { $0.completed == completed }.sorted {
                completed ? ($0.date ?? .distantPast) > ($1.date ?? .distantPast) : ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture)
            }
            if !rows.isEmpty {
                sectionTitle(completed ? "Completed" : "Planned")
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            var updated = row
                            updated.completed.toggle()
                            save(updated)
                        } label: {
                            Image(systemName: completed ? "checkmark.square.fill" : "square")
                                .font(.system(size: 19)).foregroundStyle(completed ? ink : muted)
                        }.buttonStyle(.plain).accessibilityLabel((completed ? "Reopen " : "Complete ") + row.title)
                        Button { draft = row } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                rowTitle(row.title).strikethrough(completed)
                                if let workout = row.workout {
                                    HStack(spacing: 5) { Text("\(workout.minutes) min"); TagPill(text: workout.activity) }
                                }
                                if let date = row.date { Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())) }
                                if !row.body.isEmpty { Text(row.body).lineLimit(2) }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("Edit workout")
                        if !completed, let start = row.date, let minutes = row.workout?.minutes {
                            ToolButton(icon: "calendar.badge.plus", hint: "Draft calendar event") {
                                planner.editor = Editor(item: Item(kind:.event,title:row.title,body:row.body,date:start,end:start.addingTimeInterval(Double(minutes)*60),timeZone:TimeZone.current.identifier))
                            }
                        }
                    }.font(.system(size: 11)).foregroundStyle(muted).padding(.vertical, 6)
                }
            }
        }
    }
    private func save(_ record: Item) {
        do { try planner.saveNutrition(record) } catch { planner.message = error.localizedDescription }
    }
    private func rowTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(ink)
    }
    private func rowIcon(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 14)).foregroundStyle(muted).frame(width: 18, height: 18)
    }
    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(muted).padding(.top, 8).padding(.bottom, 4)
    }
    private func empty(_ title: String, _ detail: String, _ icon: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(muted)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(muted).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 32)
    }
}
private struct MealForm: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @State var record: Item
    @State private var ingredients: String
    @State private var issue = ""
    @State private var removing = false
    init(record:Item) {
        _record = State(initialValue:record)
        _ingredients = State(initialValue:record.meal?.ingredients.joined(separator:", ") ?? "")
    }
    var body: some View {
        PlannerEditorSheet(title: record.revision == 0 ? "Add recipe" : "Edit recipe", icon: "fork.knife") {
            TextField("Recipe name",text:$record.title)
                .textFieldStyle(.plain).font(.system(size: 24, weight: .semibold))
            TextField("Ingredients, comma separated",text:$ingredients,axis:.vertical)
            let choices = planner.nutritionRecords.filter { !$0.deleted && $0.grocery != nil }.map { $0.grocery?.ingredient.isEmpty == false ? $0.grocery!.ingredient : $0.title }
            if !choices.isEmpty {
                Menu("Add from pantry") {
                    ForEach(Set(choices).sorted(),id:\.self) { choice in
                        Button(choice) { ingredients += (ingredients.isEmpty ? "" : ", ") + choice }
                    }
                }
            }
            LabeledContent("Cooking time") { TextField("Minutes",value:Binding(get:{record.meal!.minutes},set:{record.meal!.minutes = $0}),format:.number).frame(width:55); Text("min").foregroundStyle(muted) }
            Divider()
            Text("Cooking instructions").font(.headline)
            TextField("Steps",text:$record.body,axis:.vertical).lineLimit(2...6)
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        } actions: {
            if record.revision > 0 { Button("Remove",role:.destructive) { removing = true } }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save recipe") { save() }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ingredients.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.plannerSheetSize(width: 480, height: 400)
        .confirmationDialog("Remove this recipe?",isPresented:$removing) { Button("Remove recipe",role:.destructive) { save(remove:true) } }
    }
    private func save(remove:Bool = false) {
        var next = record
        var seen = Set<String>()
        next.meal?.ingredients = ingredients.split(separator:",").map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        next.deleted = remove
        do { try planner.saveNutrition(next); dismiss() } catch { issue = error.localizedDescription }
    }
}

private struct WorkoutForm: View {
    @EnvironmentObject var planner: Planner
    @Environment(\.dismiss) var dismiss
    @State var record: Item
    @State private var issue = ""
    @State private var removing = false
    var body: some View {
        PlannerEditorSheet(title: record.revision == 0 ? "Add workout" : "Edit workout", icon: "figure.run") {
            TextField("Session name", text:$record.title)
                .textFieldStyle(.plain).font(.system(size: 24, weight: .semibold))
            Picker("Activity", selection:Binding(get:{ record.workout!.activity },set:{ record.workout!.activity = $0 })) {
                ForEach(["Strength","Run","Ride","Swim","Walk","Mobility","Other"],id:\.self) { Text($0).tag($0) }
            }
            DatePicker("Session",selection:Binding(get:{ record.date ?? .now },set:{ record.date = $0 }))
            LabeledContent("Duration") { TextField("Minutes", value:Binding(get:{ record.workout!.minutes },set:{ record.workout!.minutes = $0 }), format:.number).frame(width:55); Text("min").foregroundStyle(muted) }
            Divider()
            Text("Session notes").font(.headline)
            TextField("Notes",text:$record.body,axis:.vertical).lineLimit(2...5)
            Toggle("Completed",isOn:$record.completed)
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        } actions: {
            if record.revision > 0 { Button("Remove",role:.destructive) { removing = true } }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save workout") { save() }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.plannerSheetSize(width: 480, height: 460)
        .confirmationDialog("Remove this workout?",isPresented:$removing) { Button("Remove workout",role:.destructive) { save(remove:true) } }
    }
    private func save(remove:Bool = false) {
        do {
            var next = record
            next.deleted = remove
            try planner.saveNutrition(next)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
