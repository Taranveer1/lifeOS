import SwiftUI

@main struct LifeOSMobileApp: App {
    @StateObject private var agenda = AgendaService()
    @StateObject private var surface = TodaySurface()
    @State private var settings = false
    @AppStorage("lifeos.appearance") private var appearance = "System"
    @State private var coach = false
    @State private var planSection = "Calendar"
    @State private var fitnessSection = "Training"
    @StateObject private var board = PhoneTasks()
    #if PERSONAL_TEST_BUILD
    @StateObject private var breaks = PersonalBreakStore()
    #else
    @StateObject private var screen = ScreenTimeStore()
    #endif
    @State private var tab = LifeTab.home
    @StateObject private var journal = Journal()
    @StateObject private var health = ActivityStore()
    @Environment(\.scenePhase) private var phase

    init() {
        let appearance = UISegmentedControl.appearance()
        appearance.selectedSegmentTintColor = UIColor(Ink.text)
        appearance.backgroundColor = UIColor(Ink.raised)
        appearance.setTitleTextAttributes(
            [.foregroundColor: UIColor(Ink.paper)],
            for: .selected
        )
        appearance.setTitleTextAttributes(
            [.foregroundColor: UIColor(Ink.muted)],
            for: .normal
        )
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                MobileHeader(settings: { settings = true }, coach: { coach = true })
                TabView(selection: $tab) {
                    LifeHome(tab: $tab, planSection: $planSection, fitnessSection: $fitnessSection, openCoach: { coach = true })
                        .tabItem { Label("Today", systemImage: "sun.horizon") }.tag(LifeTab.home)
                    TodayView()
                        .tabItem { Label("Food", systemImage: "fork.knife") }.tag(LifeTab.food)
                    FitnessHub(selected: $fitnessSection)
                        .tabItem { Label("Fitness", systemImage: "figure.run") }.tag(LifeTab.activity)
                    PlanHub(section: $planSection) { tab = .shield }
                        .tabItem { Label("Plan", systemImage: "calendar") }.tag(LifeTab.tasks)
                    ScreenTimePage(isSheet: false)
                        .tabItem { Label("Shield", systemImage: "hourglass") }.tag(LifeTab.shield)
                }
            }.background(Ink.paper).foregroundStyle(Ink.text)
            .preferredColorScheme(appearance == "System" ? nil : appearance == "Light" ? .light : .dark)
            .sheet(isPresented:$settings) { MobileSettings() }
            .onOpenURL { url in
                guard url.scheme == "lifeos", url.host == "today" else { return }
                switch url.lastPathComponent { case "food": tab = .food; case "tasks": planSection = "Tasks"; tab = .tasks; case "training": fitnessSection = "Training"; tab = .activity; case "shield": tab = .shield; default: tab = .home }
            }
            .sheet(isPresented:$coach) { CoachView() }
            .sheet(isPresented:Binding(get:{ agenda.destination != nil },set:{ if !$0 { agenda.destination = nil } })) {
                if let route = agenda.destination {
                    NotificationDestination(route: route) {
                        agenda.destination = nil
                        tab = .shield
                    }
                }
            }
            .onReceive(journal.$data) { _ in Task { await Task.yield(); agenda.reconcile(journal:journal,board:board); if phase == .active { await surface.update(journal,board) } } }
            .onReceive(board.$tasks) { _ in Task { await Task.yield(); agenda.reconcile(journal:journal,board:board); if phase == .active { await surface.update(journal,board) }
                if board.ready, board.issue == nil, let clock = journal.data.focusTimer,
                   let task = board.tasks.first(where: { $0.id.lastPathComponent == clock.key }), task.completed {
                    journal.finishFocus(for: clock.key, at: task.completedAt ?? .now)
                }
            } }
            .onChange(of:health.updated) { _,_ in journal.autoMatch(health.workouts) }
            .environmentObject(surface).environmentObject(journal).environmentObject(health).environmentObject(board).environmentObject(agenda)
            #if PERSONAL_TEST_BUILD
            .environmentObject(breaks)
            #else
            .environmentObject(screen)
            .sheet(isPresented: $screen.showingPage) { ScreenTimePage().environmentObject(screen).environmentObject(board) }
            #endif
            .tint(Ink.signal)
            .alert("Reminders",isPresented:Binding(get:{ agenda.alertError != nil },set:{ if !$0 { agenda.alertError = nil } })) { Button("OK") { agenda.alertError = nil } } message: { Text(agenda.alertError ?? "") }
            .alert("Journal storage", isPresented: Binding(get: { journal.error != nil }, set: { if !$0 { journal.error = nil } })) {
                Button("OK") { journal.error = nil }
            } message: { Text(journal.error ?? "") }
            .task(id: phase) {
                guard phase == .active else { return }
                #if PERSONAL_TEST_BUILD
                board.didRefresh = breaks.reconcile
                #else
                board.didRefresh = screen.reconcile
                screen.refresh(board: board)
                #endif
                board.mirror.legacyEstimates = journal.data.estimates ?? [:]
                board.mirror.legacyOrder = journal.data.taskOrder ?? []
                agenda.refreshAccess()
                agenda.recoverPublication(journal)
                await board.refresh()
                await surface.update(journal,board,foreground:true)
                while !Task.isCancelled {
                    await surface.update(journal,board)
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    #if PERSONAL_TEST_BUILD
                    if board.mirror.enabled || board.linked != nil || breaks.needsDayRefresh { await board.refresh() }
                    #else
                    if board.mirror.enabled || board.linked != nil || screen.policy != nil { await board.refresh() }
                    if screen.policy != nil { screen.refresh(board: board) }
                    #endif
                }
            }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await health.refresh()
                    do { try await Task.sleep(for: .seconds(300)) } catch { return }
                }
            }
        }
    }
}

private struct MobileHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var settings: () -> Void
    var coach: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 9) {
                Image("LifeMark")
                    .resizable().scaledToFit().frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text("LifeOS").font(.system(.headline, design: .serif).weight(.bold)).tracking(-0.4)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: coach) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.caption.weight(.bold)).foregroundStyle(Ink.onHero)
                    if !typeSize.isAccessibilitySize {
                        Text("Ask LifeOS").foregroundStyle(Ink.onHero)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(Ink.hero, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }.accessibilityLabel("Ask LifeOS")
            Button(action: settings) {
                Image(systemName: "slider.horizontal.3").font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(Ink.raised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel("Settings")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Ink.text)
        .padding(.leading, 20).padding(.trailing, 12)
        .padding(.vertical, 4)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .background(Ink.paper)
    }
}

private enum JournalSheet: Identifiable {
    case edit(Entry), target, calendar, pantry, meal, library
    var id: String {
        switch self {
        case .edit(let e): e.id.uuidString
        case .pantry: "pantry"
        case .meal: "meal"
        case .target: "target"
        case .calendar: "calendar"
        case .library: "library"
        }
    }
}

struct TodayView: View {
    @EnvironmentObject private var journal: Journal
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var date = Calendar.current.startOfDay(for: .now)
    @State private var sheet: JournalSheet?
    @State private var added: [Entry] = []
    @ScaledMetric(relativeTo: .largeTitle) private var calorieSize: CGFloat = 46
    private let cal = Calendar.current

    var body: some View {
        let entries = journal.entries(on: date)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    dayPicker
                    energySummary(entries)
                    FoodCaptureButtons(date: date, photograph: { sheet = .meal }) { added = [] }
                    if !journal.recentPortions.isEmpty { recentFoods }
                    mealDiary(entries)
                }
                .pageStyle()
            }
            .background(Ink.paper)
            .foregroundStyle(Ink.text)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) {
                if let last = added.last, cal.isDate(last.date, inSameDayAs: date) {
                    HStack {
                        Label("Added to \(last.meal.rawValue.lowercased())", systemImage: "checkmark.circle.fill")
                        Spacer()
                        Button("Undo") {
                            let ids = Set(added.map(\.id))
                            if journal.change({ $0.entries.removeAll { ids.contains($0.id) } }) { added = [] }
                        }.bold().frame(minHeight: 44)
                    }
                    .font(.subheadline).padding(.horizontal, 18)
                    .foregroundStyle(Ink.onHero).background(Ink.hero, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 20).padding(.bottom, 4)
                }
            }
            .sensoryFeedback(.success, trigger: added.last?.id) { _, next in next != nil }
            .onChange(of: sheet?.id) { _, next in if next != nil { added = [] } }
            .sheet(item: $sheet) { which in
                switch which {
                case .edit(let entry):
                    if entry.serving != nil { RestaurantOrderView(date: entry.date, editing: entry) }
                    else { FoodSheet(date: entry.date, editing: entry) }
                case .pantry: PantryView()
                case .meal: CoachView(day: date, mealMode: true)
                case .target: TargetSheet(day: date)
                case .library: FoodLibrarySheet(day: date)
                case .calendar:
                    VStack {
                        DatePicker("Journal date", selection: $date, in: ...Date.now, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                        Button("View journal") { sheet = nil }.buttonStyle(SolidButton())
                    }.padding().presentationDetents([.medium, .large])
                }
            }
        }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return layout {
            PageTitle(brand: date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                      title: cal.isDateInToday(date) ? "Today’s journal" : "Food journal")
            HStack(spacing: 4) {
                Button { sheet = .pantry } label: {
                    Text("Pantry").font(.subheadline.weight(.semibold))
                        .padding(.leading, 12).padding(.trailing, 3).frame(minHeight: 44)
                }.accessibilityLabel("Pantry")
                Button { sheet = .calendar } label: {
                    Image(systemName: "calendar").frame(width: 44, height: 44)
                }.accessibilityLabel("Choose journal date")
            }
            .font(.body.weight(.medium))
            .background(Ink.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(Ink.line) }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var dayPicker: some View {
        let today = cal.startOfDay(for: .now)
        let dayOffset = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: today).day ?? 0
        let page = max(0, dayOffset) / 7
        let days = (-6...0).compactMap { cal.date(byAdding: .day, value: $0 - 7 * page, to: today) }
        if typeSize.isAccessibilitySize {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { dayButtons(days) }
                    .onAppear { proxy.scrollTo(cal.startOfDay(for: date), anchor: .center) }
                    .onChange(of: date) { _, newDate in
                        proxy.scrollTo(cal.startOfDay(for: newDate), anchor: .center)
                    }
            }
        } else {
            dayButtons(days)
        }
    }

    private func dayButtons(_ days: [Date]) -> some View {
        HStack(spacing: 2) {
            ForEach(days, id: \.self) { day in
                let selected = cal.isDate(day, inSameDayAs: date)
                Button { date = cal.startOfDay(for: day) } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption.weight(.semibold))
                            .foregroundStyle(selected ? Ink.paper : Ink.muted)
                        Text(day.formatted(.dateTime.day())).font(.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(selected ? Ink.paper : Ink.text)
                    }
                    .frame(minWidth: typeSize.isAccessibilitySize ? 76 : nil, maxWidth: .infinity, minHeight: 46)
                    .padding(.vertical, 3)
                    .background(selected ? Ink.signal : .clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(day)
            }
        }
    }

    private func energySummary(_ entries: [Entry]) -> some View {
        let energy = LoggedEnergy(entries)
        let total = energy.calories ?? 0
        let partial = energy.isPartial
        let allUnknown = partial && energy.calories == nil
        let goal = journal.data.goal(on: date)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                if let goal, goal > 0, !allUnknown {
                    RingGauge(progress: total / Double(goal), tint: Ink.signal, lineWidth: 6) {
                        Image(systemName: "flame.fill").font(.callout).foregroundStyle(Ink.signal)
                    }
                    .frame(width: 52, height: 52)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Kicker(partial ? "Known energy" : "Energy logged").foregroundStyle(Ink.signal)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            energyNumber(allUnknown ? "—" : total.whole)
                            Text("calories").font(.headline).foregroundStyle(Ink.muted)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            energyNumber(allUnknown ? "—" : total.whole)
                            Text("calories").font(.headline).foregroundStyle(Ink.muted)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    WeekEnergy(entries: journal.data.entries, ending: date).frame(width: 90)
                }
            }
            if partial { Text("Calories are unavailable for some servings.").font(.footnote).foregroundStyle(Ink.muted) }
            Button { sheet = .target } label: {
                HStack(spacing: 8) {
                    Image(systemName: "scope").foregroundStyle(Ink.signal)
                    Text(goal.map { "Daily goals · \($0.formatted()) kcal" } ?? "Set daily goals")
                        .font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let goal, goal > 0 && !allUnknown {
                ProgressView(value: min(max(total / Double(goal), 0), 1)).tint(Ink.signal)
                    .accessibilityLabel("Daily calorie goal")
            }
            Divider()
            MacroStrip(entries: entries, goals: journal.data.macroGoals)
            Button { sheet = .library } label: {
                Label("Food Library", systemImage: "books.vertical")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.buttonStyle(.plain)
        }.panel()
    }

    private func energyNumber(_ value: String) -> some View {
        Text(value).font(.system(size: calorieSize, weight: .medium, design: .serif)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.65)
    }

    private var recentFoods: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add again").font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(journal.recentPortions) { entry in
                        Button {
                            copy([entry], to: date, meal: cal.isDateInToday(date) ? .current : entry.meal)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.food.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(entry.portionLabel).font(.caption).foregroundStyle(Ink.muted)
                                }.frame(maxWidth: 180, alignment: .leading)
                                Image(systemName: "plus.circle").foregroundStyle(Ink.signal)
                            }
                            .multilineTextAlignment(.leading).padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(Ink.surface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(entry.food.name), \(entry.portionLabel) again")
                        .accessibilityIdentifier("repeat-\(entry.food.id)")
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    private func mealDiary(_ entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Food diary").font(.system(.title2, design: .serif).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(date.formatted(.dateTime.month(.abbreviated).day())).font(.subheadline).foregroundStyle(Ink.muted)
            }
            if entries.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your first bite goes here.").font(.headline)
                        Text("Search for a food or scan its barcode to log a portion.")
                            .font(.subheadline).foregroundStyle(Ink.muted)
                    }
                } icon: {
                    Image(systemName: "fork.knife").foregroundStyle(Ink.signal)
                }.panel()
            } else {
                ForEach(Meal.allCases, id: \.self) { meal in
                    let items = entries.filter { $0.meal == meal }
                    if !items.isEmpty { mealSection(meal, entries: items) }
                }
            }
        }
    }

    private func mealSection(_ meal: Meal, entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label {
                    Text(meal.rawValue).font(.headline)
                } icon: { Image(systemName: meal.icon).foregroundStyle(Ink.signal) }
                Spacer()
                if !cal.isDateInToday(date) {
                    Button("Repeat today") { copy(entries, to: cal.startOfDay(for: .now), meal: meal) }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityLabel("Repeat \(meal.rawValue.lowercased()) today")
                }
            }
            ForEach(entries) { entry in
                Divider()
                Button { sheet = .edit(entry) } label: {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.food.name).font(.body)
                            Text(entry.portionLabel).font(.caption).foregroundStyle(Ink.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.unknownEnergy ? "Calories unknown" : "\(entry.energy.whole) kcal")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .frame(minHeight: 44).padding(.vertical, 3).multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.panel()
    }

    private func copy(_ entries: [Entry], to day: Date, meal: Meal) {
        let copies = journal.copyEntries(entries, to: day, meal: meal)
        if !copies.isEmpty { date = day; added = copies }
    }
}

private enum FoodRoute: Identifiable {
    case search(Date), scan(Date), order(Date)
    var id: String {
        switch self { case .search: "search"; case .scan: "scan"; case .order: "order" }
    }
}

struct FoodCaptureButtons: View {
    var date: Date
    var photograph: (() -> Void)? = nil
    var onOpen: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: FoodRoute?

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(spacing: 6) {
            layout {
                Button { onOpen(); sheet = .search(date) } label: {
                    Label("Search foods", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(Ink.paper)
                        .background(Ink.text, in: RoundedRectangle(cornerRadius: 12))
                }
                Button { onOpen(); sheet = .scan(date) } label: {
                    Label("Scan barcode", systemImage: "barcode.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line) }
                }
            }.font(.subheadline.weight(.semibold))

            layout {
                Button { onOpen(); sheet = .order(date) } label: {
                    Label("Restaurant meal", systemImage: "receipt")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityLabel("Restaurant meal or order screenshot")
                if let photograph {
                    Button { onOpen(); photograph() } label: {
                        Label("Photo or description", systemImage: "camera")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.accessibilityLabel("Photograph or describe a meal")
                }
            }.font(.subheadline.weight(.medium)).foregroundStyle(Ink.text)
        }
        .buttonStyle(.plain)
        .sheet(item: $sheet) { route in
            switch route {
            case .search(let day): FoodSheet(date: day)
            case .order(let day): RestaurantOrderView(date: day)
            case .scan(let day): FoodSheet(date: day, scanBarcode: true)
            }
        }
    }
}

struct TargetSheet: View {
    @EnvironmentObject var journal: Journal
    @Environment(\.dismiss) var dismiss
    let day: Date
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Calories") {
                    goalField("Calories", unit: "kcal", value: $calories)
                    if let training = journal.data.fuelTargets?[PlanningLane.dayKey(day)] {
                        Text("Your training plan uses \(training.formatted()) kcal for this day.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    goalField("Protein", unit: "g", value: $protein)
                    goalField("Carbs", unit: "g", value: $carbs)
                    goalField("Fat", unit: "g", value: $fat)
                } header: { Text("Macros") } footer: { Text("Leave a goal blank to clear it.") }
            }.navigationTitle("Daily goals")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    if journal.change({ data in
                        data.calorieTarget = Int(calories)
                        data.macroGoals = MacroGoals(protein: Int(protein), carbs: Int(carbs), fat: Int(fat))
                    }) { dismiss() }
                }.disabled(!valid(calories, through: 50_000) || ![protein, carbs, fat].allSatisfy { valid($0, through: 10_000) }) }
            }
        }.onAppear {
            calories = journal.data.calorieTarget.map(String.init) ?? ""
            protein = journal.data.macroGoals?.protein.map(String.init) ?? ""
            carbs = journal.data.macroGoals?.carbs.map(String.init) ?? ""
            fat = journal.data.macroGoals?.fat.map(String.init) ?? ""
        }
        .presentationDetents([.large])
    }

    private func valid(_ value: String, through maximum: Int) -> Bool {
        value.isEmpty || Int(value).map { (1...maximum).contains($0) } == true
    }

    private func goalField(_ name: String, unit: String, value: Binding<String>) -> some View {
        HStack {
            Text(name).accessibilityHidden(true)
            Spacer()
            TextField("Optional", text: value).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing).frame(maxWidth: 105)
                .accessibilityLabel("\(name) goal in \(unit == "g" ? "grams" : "calories")")
                .accessibilityIdentifier("goal-\(name.lowercased())")
            Text(unit).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}

private struct FoodLibrarySheet: View {
    @EnvironmentObject private var journal: Journal
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Food?
    @State private var removing: Food?
    let day: Date

    var body: some View {
        NavigationStack {
            let words = RestaurantCatalog.words(query)
            let foods = journal.data.library.filter { food in
                let searchable = RestaurantCatalog.words((food.brand ?? "") + " " + food.name).joined(separator: " ")
                return words.allSatisfy(searchable.contains)
            }
            List(foods) { food in
                HStack {
                    Button { selected = food } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(food.name).font(.body.weight(.medium))
                            Text("\(food.source) · \(food.nutritionSummary)").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Menu {
                        Button("Remove from Library", systemImage: "trash", role: .destructive) { removing = food }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }.accessibilityLabel("Manage \(food.name)")
                }.swipeActions(allowsFullSwipe: false) {
                    Button("Remove", systemImage: "trash", role: .destructive) { removing = food }
                }
            }
            .overlay {
                if foods.isEmpty {
                    if words.isEmpty { ContentUnavailableView("No saved foods", systemImage: "books.vertical") }
                    else { ContentUnavailableView.search(text: query) }
                }
            }
            .navigationTitle("Food Library")
            .searchable(text: $query, prompt: "Search saved foods")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(item: $selected) { FoodSheet(date: day, initialFood: $0) }
            .confirmationDialog("Remove from Food Library?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { food in
                Button("Remove from Library", role: .destructive) { _ = journal.removeFromLibrary(food) }
            } message: { food in
                Text("\(food.name) will be removed from saved foods and Add again. Diary entries will still be available.")
            }
        }
    }
}
