import SwiftUI
import Charts

struct WeightView: View {
    @EnvironmentObject private var journal: Journal
    @AppStorage("SavorWeightUnit") private var pounds = false
    @State private var adding = false
    @State private var editing: WeighIn?
    private var weights: [WeighIn] { journal.data.weights.sorted { $0.date < $1.date } }
    private var unit: String { pounds ? "lb" : "kg" }
    private func shown(_ kg: Double) -> Double { pounds ? kg * 2.20462262185 : kg }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageTitle(brand: "LifeOS  /  Body journal", title: "Weight trend")
                NavigationLink("Training and weight goal") { FuelPlanView() }
                Button { adding = true } label: { Label("Add weigh-in", systemImage: "plus") }.buttonStyle(SolidButton())
                Picker("Weight unit", selection: $pounds) { Text("Kilograms").tag(false); Text("Pounds").tag(true) }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 14) {
                    Kicker("Latest weigh-in").foregroundStyle(Ink.muted)
                    if let last = weights.last {
                        Text("\(shown(last.kg).amount) \(unit)").font(.system(size: 42, design: .serif))
                        Text(last.date.formatted(date: .long, time: .omitted)).font(.caption)
                        let points = weights.map { shown($0.kg) }
                        let low = points.min() ?? 0, high = points.max() ?? 0
                        Chart(weights) { w in
                            LineMark(x: .value("Date", w.date), y: .value(unit, shown(w.kg))).foregroundStyle(Ink.forest)
                            PointMark(x: .value("Date", w.date), y: .value(unit, shown(w.kg))).foregroundStyle(Ink.forest)
                        }.chartYScale(domain: (low - 1)...(high + 1)).frame(height: 145)
                    } else {
                        Image(systemName: "scalemass").font(.largeTitle).foregroundStyle(Ink.forest)
                        Text("Start your weight history").font(.system(.title2, design: .serif))
                        Text("Record a weigh-in to see how your weight changes over time.").font(.subheadline).foregroundStyle(Ink.muted)
                    }
                }.panel()
                if !weights.isEmpty {
                    Text("Weigh-ins").font(.system(.title, design: .serif))
                    ForEach(weights.reversed()) { w in
                        Button { editing = w } label: {
                            HStack { Text(w.date.formatted(date: .abbreviated, time: .omitted)); Spacer(); Text("\(shown(w.kg).amount) \(unit)").bold(); Image(systemName: "chevron.right").font(.caption) }.panel()
                        }.buttonStyle(.plain)
                    }
                }
            }.pageStyle()
        }.background(Ink.paper).foregroundStyle(Ink.text)
        .sheet(isPresented: $adding) { WeightSheet(pounds: pounds) }
        .sheet(item: $editing) { WeightSheet(pounds: pounds, existing: $0) }
    }
}

struct WeightSheet: View {
    @EnvironmentObject var journal: Journal
    @Environment(\.dismiss) var dismiss
    var pounds: Bool
    var existing: WeighIn?
    @State private var value = ""
    @State private var date = Date.now
    @State private var removing = false
    @FocusState private var enteringWeight: Bool
    var kg: Double? {
        guard let n = try? Double(value, format: .number, lenient: false) else { return nil }
        let kg = pounds ? n / 2.20462262185 : n
        return (0.1...1000).contains(kg) ? kg : nil
    }
    var body: some View {
        NavigationStack {
            Form {
                HStack { Text("Weight"); TextField("Weight", text: $value).multilineTextAlignment(.trailing).keyboardType(.decimalPad).focused($enteringWeight); Text(pounds ? "lb" : "kg") }
                if existing == nil, let last = journal.data.weights.max(by: { $0.date < $1.date }) {
                    let recent = pounds ? last.kg * 2.20462262185 : last.kg
                    Button("Use last weigh-in · \(recent.amount) \(pounds ? "lb" : "kg")") {
                        value = recent.formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
                    }
                }
                DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                if existing != nil { Button("Remove weigh-in", role: .destructive) { removing = true } }
            }.navigationTitle("Weigh-in").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    if let kg, journal.change({ state in
                        state.weights.removeAll { $0.id == existing?.id }
                        state.weights.append(WeighIn(id: existing?.id ?? UUID(), date: date, kg: kg))
                    }) { dismiss() }
                }.disabled(kg == nil) }
            }
            .confirmationDialog("Remove this weigh-in?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { if journal.change({ $0.weights.removeAll { $0.id == existing?.id } }) { dismiss() } }
            }
        }.onAppear {
            enteringWeight = existing == nil
            if let existing {
                date = existing.date
                value = (pounds ? existing.kg * 2.20462262185 : existing.kg).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
            }
        }.presentationDetents([.medium, .large])
    }
}

struct ProgramView: View {
    @EnvironmentObject private var journal: Journal
    @State private var focus = Focus.meals
    @State private var replacing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                PageTitle(brand: "LifeOS  /  Weekly practice", title: "Your program")
                if let program = journal.data.program {
                    let current = program.index(on: .now)
                    VStack(alignment: .leading, spacing: 11) {
                        Kicker(current >= 7 ? "Week in review" : "Seven-day program")
                        Text(program.focus.rawValue).font(.system(.title, design: .serif))
                        Text("\(program.completed.count) of 7 days complete").font(.subheadline)
                        ProgressView(value: Double(program.completed.count), total: 7).tint(Ink.citrus)
                    }.padding(20).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Ink.paper).background(Ink.forest, in: RoundedRectangle(cornerRadius: 22))
                    if (0..<7).contains(current) {
                        programDay(current, program: program, current: current)
                        DisclosureGroup("Other days this week") {
                            VStack(spacing: 8) {
                                ForEach((0..<7).filter { $0 != current }, id: \.self) { i in
                                    programDay(i, program: program, current: current)
                                }
                            }.padding(.top, 8)
                        }
                    } else {
                        ForEach(0..<7) { i in programDay(i, program: program, current: current) }
                    }
                }
                if journal.data.program == nil {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Choose your focus").font(.system(.title2, design: .serif))
                        programPicker
                    }.panel()
                } else {
                    DisclosureGroup("Start another week") { programPicker.padding(.top, 8) }.panel()
                }
            }.pageStyle()
        }.background(Ink.paper).foregroundStyle(Ink.text)
        .confirmationDialog("Replace your current week and its checkmarks?", isPresented: $replacing, titleVisibility: .visible) {
            Button("Start new week") { start() }
        }
    }
    private var programPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Focus", selection: $focus) {
                ForEach(Focus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            Button("Start my program") {
                if journal.data.program != nil { replacing = true } else { start() }
            }.buttonStyle(SolidButton())
        }
    }
    private func programDay(_ i: Int, program: Program, current: Int) -> some View {
        let item = program.focus.days[i]
        let day = Calendar.current.date(byAdding: .day, value: i, to: program.start)!
        let done = program.completed.contains(i)
        return Button {
            _ = journal.change { state in
                if done { state.program?.completed.remove(i) } else { state.program?.completed.insert(i) }
            }
        } label: {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: done ? "checkmark.circle.fill" : i > current ? "clock" : "circle").font(.title3).foregroundStyle(Ink.forest)
                VStack(alignment: .leading, spacing: 5) {
                    Kicker((current == i ? "Today · " : "") + day.formatted(.dateTime.month(.abbreviated).day()))
                    Text(item.0).font(.headline)
                    Text(item.1).font(.subheadline).foregroundStyle(Ink.muted)
                }
            }.panel()
        }.buttonStyle(.plain).disabled(i > current).accessibilityValue(done ? "Complete" : i > current ? "Upcoming" : "Incomplete")
    }
    private func start() { _ = journal.change { $0.program = Program(focus: focus, start: Calendar.current.startOfDay(for: .now)) } }
}
