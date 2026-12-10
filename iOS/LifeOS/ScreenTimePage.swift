import SwiftUI
#if !PERSONAL_TEST_BUILD
import FamilyControls
import ManagedSettings
import DeviceActivity
#endif

struct ScreenTimeLink: View {
    var body: some View {
        ScreenTimeButton {
            Label("Screen Time", systemImage: "hourglass")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Ink.raised, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Screen Time")
    }
}

struct ScreenTimeButton<Content: View>: View {
    @ViewBuilder let label: () -> Content
    #if PERSONAL_TEST_BUILD
    @State private var showing = false
    #else
    @EnvironmentObject private var screen: ScreenTimeStore
    #endif
    var body: some View {
        Button {
            #if PERSONAL_TEST_BUILD
            showing = true
            #else
            screen.showingPage = true
            #endif
        } label: { label() }
        .buttonStyle(.plain)
        #if PERSONAL_TEST_BUILD
        .sheet(isPresented: $showing) { ScreenTimePage() }
        #endif
    }
}

private struct MinutesPicker: View {
    @Binding var minutes: Int
    let remaining: Int

    var body: some View {
        Stepper(value: $minutes, in: 1...max(1, remaining)) {
            Text("\(minutes) min").monospacedDigit().font(.headline)
        }
        .accessibilityLabel("Session length")
        .accessibilityValue("\(minutes) minutes")
        .onAppear { clamp() }
        .onChange(of: remaining) { _, _ in clamp() }
    }
    private func clamp() { minutes = max(1, min(minutes, remaining)) }
}

#if PERSONAL_TEST_BUILD
private struct BreakDay: Codable, Equatable {
    var date: Date
    var required: Set<String> = []
    var sessions = 0 // Previously saved sessions reserved 15 minutes each.
    var reservedMinutes: Int?
    var ends: Date?
}

@MainActor final class PersonalBreakStore: ObservableObject {
    private let defaults: UserDefaults
    @Published private(set) var budget: Int
    @Published private var day: BreakDay
    @Published private(set) var outstanding: Set<String> = []
    @Published private(set) var verified = false
    private let dayKey = "LifeOS.breakDay"
    private let budgetKey = "LifeOS.breakBudget"
    static let limits = [15, 30, 45, 60, 90, 120]

    init(defaults: UserDefaults = .standard) {
        var defaults = defaults
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["SAVOR_UI_TEST"], let id = UUID(uuidString: value) {
            defaults = UserDefaults(suiteName: id.uuidString) ?? defaults
        }
        #endif
        self.defaults = defaults
        let saved = defaults.integer(forKey: budgetKey)
        budget = Self.limits.contains(saved) ? saved : 90
        day = defaults.data(forKey: dayKey).flatMap { try? JSONDecoder().decode(BreakDay.self, from: $0) } ?? BreakDay(date: .now)
    }

    func reconcile(_ board: PhoneTasks) {
        let now = Date.now
        let old = day
        if !Calendar.current.isDate(day.date, inSameDayAs: now) {
            let lastEnd = day.ends
            day = BreakDay(date: now)
            if let lastEnd, lastEnd.addingTimeInterval(300) > now { day.ends = lastEnd }
        }
        let completed = board.tasks.filter { $0.completed && $0.completedAt.map(Calendar.current.isDateInToday) == true }
        func key(_ row: WorkspaceTask) -> String { row.id.lastPathComponent.lowercased() }
        let today = board.today(on: now) + completed.filter { $0.lane(on: now) == .today }
        day.required.formUnion(today.map(key))
        outstanding = day.required.subtracting(completed.map(key))
        verified = board.ready && board.issue == nil && !day.required.isEmpty && outstanding.isEmpty
        if old != day { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(day) { defaults.set(data, forKey: dayKey) }
    }
    var needsDayRefresh: Bool { !Calendar.current.isDateInToday(day.date) }
    func allocated(_ now: Date) -> Int {
        Calendar.current.isDate(day.date, inSameDayAs: now) ? (day.reservedMinutes ?? day.sessions * 15) : 0
    }
    func setBudget(_ value: Int) {
        guard allocated(.now) == 0, Self.limits.contains(value) else { return }
        budget = value
        defaults.set(value, forKey: budgetKey)
    }
    func end(at now: Date) -> Date? {
        Calendar.current.isDate(day.date, inSameDayAs: now) ? day.ends : nil
    }
    func start(_ board: PhoneTasks, minutes: Int) async {
        guard !board.busy else { return }
        await board.refresh()
        reconcile(board)
        let now = Date.now
        guard verified, minutes > 0, minutes <= budget - allocated(now), (end(at: now)?.addingTimeInterval(300) ?? .distantPast) <= now else { return }
        let end = now.addingTimeInterval(Double(minutes * 60))
        guard let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end, end <= midnight else { return }
        day.reservedMinutes = allocated(now) + minutes
        day.ends = end
        save()
    }
}

private struct ScreenTimePage: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var board: PhoneTasks
    @EnvironmentObject private var breaks: PersonalBreakStore
    @State private var minutes = 5
    @State private var adding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in session(at: tick.date) }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Today’s tasks").font(.system(.title2, design: .serif)); Spacer()
                            Button { adding = true } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                                .accessibilityLabel("Add today’s task").accessibilityIdentifier("screen-time-add-task")
                        }
                        let rows = board.tasks.filter { breaks.outstanding.contains($0.id.lastPathComponent.lowercased()) || (!$0.completed && $0.lane(on: .now) == .today) }
                        ForEach(rows) { row in MobileTaskRow(task: row) }
                        if let issue = board.issue { Text(issue).font(.footnote) }
                        else if !breaks.outstanding.subtracting(rows.map { $0.id.lastPathComponent.lowercased() }).isEmpty {
                            Text("Reconnect the original workspace to see your remaining tasks.").font(.subheadline)
                        } else if !board.ready { ProgressView() }
                        else if rows.isEmpty {
                            Text(breaks.verified ? "Today’s tasks are complete." : "Add a task for today to earn your first break.").font(.subheadline)
                        }
                    }.panel()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Daily break budget").font(.headline); Spacer()
                            Picker("Daily break budget", selection: Binding(get: { breaks.budget }, set: breaks.setBudget)) {
                                ForEach(PersonalBreakStore.limits, id: \.self) { Text("\($0) min").tag($0) }
                            }.labelsHidden().disabled(breaks.allocated(.now) > 0)
                        }
                        Text("Choose the minutes for each break. After the first break, your budget is fixed until midnight.").font(.footnote).foregroundStyle(Ink.muted)
                    }.panel()
                    Label("Breaks use a timer. iPhone app blocking and usage reports are unavailable in this build.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }.pageStyle()
            }
            .accessibilityIdentifier("personal-break-page")
            .background(Ink.paper).foregroundStyle(Ink.text)
            .navigationTitle("Screen Time").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $adding) { CaptureTaskSheet() }
            .task { await board.refresh() }
        }
    }

    private func session(at now: Date) -> some View {
        let remaining = breaks.budget - breaks.allocated(now)
        let end = breaks.end(at: now)
        return VStack(alignment: .leading, spacing: 10) {
            if let end, end > now {
                Kicker("Break in progress").foregroundStyle(Ink.heroAccent)
                Text(timerInterval: now...end, countsDown: true).monospacedDigit().font(.system(.largeTitle, design: .serif))
                Text("Break ends at " + end.formatted(date: .omitted, time: .shortened))
            } else if let end, remaining > 0, end.addingTimeInterval(300) > now {
                Kicker("Cooling down").foregroundStyle(Ink.heroAccent)
                Text(timerInterval: now...end.addingTimeInterval(300), countsDown: true).monospacedDigit().font(.system(.largeTitle, design: .serif))
                Text("Until your next break")
            } else {
                Kicker("Break time remaining").foregroundStyle(Ink.heroAccent)
                Text("\(remaining) min").font(.system(.largeTitle, design: .serif))
                if remaining == 0 { Text("Your budget resets at midnight.") }
                else if breaks.verified {
                    MinutesPicker(minutes: $minutes, remaining: remaining)
                    let fits = now.addingTimeInterval(Double(minutes * 60)) <= (Calendar.current.dateInterval(of: .day, for: now)?.end ?? now)
                    Button("Start \(minutes)-minute break") { Task { await breaks.start(board, minutes: minutes) } }
                        .disabled(!fits || board.busy)
                        .buttonStyle(.borderedProminent).tint(Ink.heroAccent).foregroundStyle(Ink.hero)
                    if !fits { Text("Choose fewer minutes before midnight.").font(.caption) }
                } else { Text("Finish today’s tasks to start a break.") }
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Ink.onHero).background(Ink.hero, in: RoundedRectangle(cornerRadius: 16))
            .environment(\.colorScheme, .dark)
    }
}
#else
struct ScreenTimePage: View {
    @EnvironmentObject private var screen: ScreenTimeStore
    @EnvironmentObject private var board: PhoneTasks
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ScreenPlan()
    @State private var weekday = Calendar.current.component(.weekday, from: .now) - 1
    @State private var choosing = false
    @State private var editing = false
    @State private var minutes = 5
    @State private var adding = false
    @State private var period = 0
    @State private var pickingOne = false
    @State private var single = FamilyActivitySelection()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in hero(at: tick.date) }
                    if !screen.authorized {
                        Button("Connect Apple Screen Time") { Task { await screen.connect() } }.buttonStyle(SolidButton())
                        Text("Allow LifeOS to shield the apps, categories and websites you select on this iPhone.").font(.footnote).foregroundStyle(Ink.muted)
                    }
                    if let issue = screen.issue {
                        VStack(alignment: .leading) {
                            Text(issue).font(.footnote)
                            Button("Retry") { screen.refresh(board: board) }
                        }.panel()
                    }
                    if let p = screen.policy, screen.authorized, p.canUse(at: .now) {
                        accessControls(p)
                    }
                    taskSection
                    settings
                    if screen.authorized, let p = screen.policy { usage(p.plan.selection) }
                }.pageStyle()
            }
            .background(Ink.paper).foregroundStyle(Ink.text)
            .navigationTitle("Screen Time").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .familyActivityPicker(isPresented: $choosing, selection: $draft.selection)
            .sheet(isPresented: $pickingOne) {
                NavigationStack {
                    FamilyActivityPicker(selection: $single)
                        .navigationTitle("One app or website")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingOne = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Choose") { screen.chosen = singleTarget; pickingOne = false }.disabled(singleTarget == nil)
                            }
                        }
                }
            }
            .sheet(isPresented: $adding) { CaptureTaskSheet() }
            .task {
                screen.refresh(board: board)
                draft = screen.policy?.pending ?? screen.policy?.plan ?? ScreenPlan()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    screen.readStatus()
                }
            }
        }
    }

    private func hero(at now: Date) -> some View {
        let p = screen.policy
        let budget = p?.limit ?? draft.budget(on: now)
        let cooling = max(0, Int(ceil(p?.cooldown?.timeIntervalSince(now) ?? 0)))
        return VStack(alignment: .leading, spacing: 10) {
            HStack { Kicker("Today’s budget"); Spacer(); Image(systemName: "hourglass") }.foregroundStyle(Ink.heroAccent)
            HStack(alignment: .firstTextBaseline) {
                Text("\(budget)").font(.system(.largeTitle, design: .serif, weight: .medium))
                Text("min / day").font(.headline)
            }
            if let p, screen.authorized {
                ProgressView(value: Double(min(max(0, p.used), budget)), total: Double(max(1, budget)))
                    .tint(Ink.heroAccent)
                    .accessibilityLabel("Reserved screen time")
                    .accessibilityValue("\(p.used) of \(budget) minutes")
            }
            Text(screen.authorized ? p?.status ?? "Choose what to protect" : "Screen Time disconnected").font(.headline)
            if let p, screen.authorized {
                if let w = p.window, w.ends > now {
                    targetLabel(w.target)
                    Text(timerInterval: now...w.ends, countsDown: true).monospacedDigit()
                } else if p.used >= budget { Text("Your budget resets at midnight.") }
                else if !p.verified { Text("Finish your Today tasks to use your minutes.") }
                else if cooling > 0 { Text(String(format: "Next session in %d:%02d", cooling / 60, cooling % 60)).monospacedDigit() }
                Text("\(max(0, budget - p.used)) min left today").font(.caption)
            } else { Text("Choose your apps, finish your tasks, then spend minutes on one app at a time.") }
        }.font(.subheadline).foregroundStyle(Ink.onHero).padding(20)
            .frame(maxWidth: .infinity, alignment: .leading).background(Ink.hero, in: RoundedRectangle(cornerRadius: 16))
            .environment(\.colorScheme, .dark)
    }

    private var singleTarget: ScreenTarget? {
        guard single.applicationTokens.count + single.webDomainTokens.count == 1, single.categoryTokens.isEmpty else { return nil }
        return single.applicationTokens.first.map(ScreenTarget.app) ?? single.webDomainTokens.first.map(ScreenTarget.site)
    }

    @ViewBuilder private func targetLabel(_ target: ScreenTarget) -> some View {
        switch target {
        case .app(let token): Label(token)
        case .site(let token): Label(token)
        }
    }

    private func accessControls(_ p: ScreenPolicy) -> some View {
        let s = p.plan.selection
        let options = s.applicationTokens.map(ScreenTarget.app) + s.webDomainTokens.map(ScreenTarget.site)
        let target = screen.chosen.flatMap { $0.isProtected(by: s) ? $0 : nil } ?? (options.count == 1 ? options[0] : nil)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Timed access").font(.system(.title2, design: .serif))
            Menu {
                ForEach(options, id: \.self) { item in Button { screen.chosen = item } label: { targetLabel(item) } }
                if !s.categoryTokens.isEmpty {
                    Button("Choose an app or website in a blocked category") { single = FamilyActivitySelection(); pickingOne = true }
                }
            } label: {
                HStack {
                    if let target { targetLabel(target) } else { Text("Choose an app or website") }
                    Spacer(); Image(systemName: "chevron.down")
                }
            }
            MinutesPicker(minutes: $minutes, remaining: p.limit - p.used)
            Button("Unlock for \(minutes) min") {
                if let target { Task { await screen.start(target: target, minutes: minutes, board: board) } }
            }.buttonStyle(SolidButton()).disabled(target == nil || screen.starting || board.busy)
            Text("Time starts immediately. The five-minute cooldown starts when access ends.").font(.footnote)
        }.panel()
    }

    private var taskSection: some View {
        let outstanding = screen.policy?.outstanding ?? []
        let rows = board.tasks.filter {
            outstanding.contains($0.id.deletingPathExtension().lastPathComponent.lowercased()) || (!$0.completed && $0.lane(on: .now) == .today)
        }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Today’s tasks").font(.system(.title2, design: .serif))
                Spacer()
                Button { adding = true } label: { Image(systemName: "plus").frame(width: 44, height: 44) }.accessibilityLabel("Add today’s task").accessibilityIdentifier("screen-time-add-task")
            }
            ForEach(rows) { row in MobileTaskRow(task: row) }
            if let issue = board.issue { Text(issue).font(.footnote) }
            if !outstanding.subtracting(rows.map { $0.id.deletingPathExtension().lastPathComponent.lowercased() }).isEmpty {
                Text("Reconnect the original task workspace to finish your required tasks.").font(.footnote)
            } else if rows.isEmpty {
                Text(screen.policy?.verified == true ? "Today’s tasks are complete." : "Add and complete a Today task to qualify for time.").font(.subheadline)
            }
        }.panel()
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            let p = screen.policy
            HStack {
                Text("Protection").font(.system(.title2, design: .serif))
                Spacer()
                if p != nil {
                    Button(editing ? "Cancel" : "Edit") {
                        if let p { draft = p.pending ?? p.plan }
                        editing.toggle()
                    }
                }
            }
            if p == nil || editing {
                Button {
                    Task {
                        if !screen.authorized { await screen.connect() }
                        choosing = screen.authorized
                    }
                } label: {
                    HStack { Label("Choose apps & websites", systemImage: "shield"); Spacer(); Text("\(draft.count)"); Image(systemName: "chevron.right") }
                }.frame(minHeight: 42)
                Picker("Day", selection: $weekday) {
                    ForEach(0..<7, id: \.self) { day in Text(Calendar.current.shortWeekdaySymbols[day]).tag(day) }
                }.pickerStyle(.segmented)
                Picker("Daily budget", selection: $draft.budgets[weekday]) {
                    ForEach(ScreenPlan.limits, id: \.self) { Text("\($0) min").tag($0) }
                }
                if p != nil { Text("Edits take effect from tomorrow. Today’s protection stays active.").font(.footnote) }
                Button(p == nil ? "Start protection" : "Save for tomorrow") {
                    screen.save(draft, board: board)
                    editing = screen.issue != nil
                }.buttonStyle(SolidButton()).disabled(draft.count == 0 || !screen.authorized)
            } else if let p {
                Text("\(p.plan.count) selected · 5 min cooldown · Midnight reset").font(.subheadline)
                if p.pending != nil { Text("Changes scheduled for tomorrow.").font(.footnote) }
            }
        }.panel()
    }

    private func usage(_ selection: FamilyActivitySelection) -> some View {
        let now = Date.now, cal = Calendar.current
        let week = cal.dateInterval(of: .weekOfYear, for: now)!
        let start = period == 0 ? cal.startOfDay(for: now) : period == 1 ? week.start : cal.date(byAdding: .weekOfYear, value: -1, to: week.start)!
        let dayEnd = cal.dateInterval(of: .day, for: now)!.end
        let range = DateInterval(start: start, end: period == 2 ? week.start : dayEnd)
        let filter = DeviceActivityFilter(segment: .daily(during: range), devices: .init([.iPhone]),
                                          applications: selection.applicationTokens, categories: selection.categoryTokens, webDomains: selection.webDomainTokens)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Selected usage").font(.system(.title2, design: .serif))
            Picker("Usage period", selection: $period) {
                Text("Today").tag(0); Text("This week").tag(1); Text("Last week").tag(2)
            }.pickerStyle(.segmented)
            DeviceActivityReport(.init("LifeOS selected usage"), filter: filter).frame(height: 250)
        }.panel()
    }
}
#endif
