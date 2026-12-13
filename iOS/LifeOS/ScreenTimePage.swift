import SwiftUI
import UserNotifications
#if !PERSONAL_TEST_BUILD
import FamilyControls
import ManagedSettings
import DeviceActivity
#endif

struct ScreenTimeLink: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Screen Time", systemImage: "hourglass")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Ink.raised, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Screen Time")
    }
}

private struct MinutesPicker: View {
    @Binding var minutes: Int
    let remaining: Int

    var body: some View {
        Stepper(value: $minutes, in: 1...max(1, remaining)) {
            Text(ActivityStore.duration(Double(minutes))).monospacedDigit().font(.headline)
        }
        .accessibilityLabel("Session length")
        .accessibilityValue("\(minutes) minutes")
        .onAppear { clamp() }
        .onChange(of: remaining) { _, _ in clamp() }
    }
    private func clamp() { minutes = max(1, min(minutes, remaining)) }
}

#if PERSONAL_TEST_BUILD
struct BreakLogEntry: Codable, Equatable, Identifiable {
    let id: UUID
    let minutes: Int
    let startedAt: Date
    let endsAt: Date
    var targetName: String?
}

private struct BreakDay: Codable, Equatable {
    var date: Date
    var required: Set<String> = []
    var sessions = 0 // Previously saved sessions reserved 15 minutes each.
    var reservedMinutes: Int?
    var ends: Date?
    var lastStarted: Date?
    var activeTarget: String?
    var history: [BreakLogEntry]?
}

@MainActor final class PersonalBreakStore: ObservableObject {
    private let defaults: UserDefaults
    @Published private(set) var budget: Int
    @Published private(set) var cooldownMinutes: Int
    @Published private(set) var apps: [String]
    @Published var selectedApp: String
    @Published private var day: BreakDay
    @Published private(set) var outstanding: Set<String> = []
    @Published private(set) var verified = false
    private let dayKey = "LifeOS.breakDay"
    private let budgetKey = "LifeOS.breakBudget"
    private let cooldownKey = "LifeOS.breakCooldown"
    private let appsKey = "LifeOS.breakApps"
    static let limits = [15, 30, 45, 60, 90, 120]
    static let cooldownOptions = [1, 3, 5, 10, 15]
    static let defaultApps = ["Instagram", "TikTok", "YouTube", "X", "Reddit"]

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
        let savedCooldown = defaults.integer(forKey: cooldownKey)
        cooldownMinutes = Self.cooldownOptions.contains(savedCooldown) ? savedCooldown : 5
        let savedApps = defaults.stringArray(forKey: appsKey) ?? Self.defaultApps
        let resolvedApps = savedApps.isEmpty ? Self.defaultApps : savedApps
        apps = resolvedApps
        selectedApp = resolvedApps.first ?? "Break"
        day = defaults.data(forKey: dayKey).flatMap { try? JSONDecoder().decode(BreakDay.self, from: $0) } ?? BreakDay(date: .now)
    }

    var cooldownSeconds: TimeInterval { TimeInterval(cooldownMinutes * 60) }

    func reconcile(_ board: PhoneTasks) {
        let now = Date.now
        let old = day
        if !Calendar.current.isDate(day.date, inSameDayAs: now) {
            let lastEnd = day.ends
            day = BreakDay(date: now)
            if let lastEnd, lastEnd.addingTimeInterval(cooldownSeconds) > now { day.ends = lastEnd }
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
    func history(on now: Date) -> [BreakLogEntry] {
        Calendar.current.isDate(day.date, inSameDayAs: now) ? (day.history ?? []) : []
    }
    func addApp(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apps.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        apps.append(trimmed)
        selectedApp = trimmed
        defaults.set(apps, forKey: appsKey)
    }
    func removeApp(_ name: String) {
        guard apps.count > 1 else { return }
        apps.removeAll { $0 == name }
        if selectedApp == name { selectedApp = apps.first ?? "Break" }
        defaults.set(apps, forKey: appsKey)
    }
    func setBudget(_ value: Int) {
        guard allocated(.now) == 0, Self.limits.contains(value) else { return }
        budget = value
        defaults.set(value, forKey: budgetKey)
    }
    func setCooldown(_ value: Int) {
        guard Self.cooldownOptions.contains(value) else { return }
        cooldownMinutes = value
        defaults.set(value, forKey: cooldownKey)
    }
    func end(at now: Date) -> Date? {
        Calendar.current.isDate(day.date, inSameDayAs: now) ? day.ends : nil
    }
    func activeStart(at now: Date) -> Date? {
        Calendar.current.isDate(day.date, inSameDayAs: now) ? day.lastStarted : nil
    }
    func activeTarget(at now: Date) -> String? {
        Calendar.current.isDate(day.date, inSameDayAs: now) ? day.activeTarget : nil
    }
    func start(_ board: PhoneTasks, minutes: Int) async {
        guard !board.busy else { return }
        await board.refresh()
        reconcile(board)
        let now = Date.now
        guard verified, minutes > 0, minutes <= budget - allocated(now), (end(at: now)?.addingTimeInterval(cooldownSeconds) ?? .distantPast) <= now else { return }
        let end = now.addingTimeInterval(Double(minutes * 60))
        guard let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end, end <= midnight else { return }
        day.reservedMinutes = allocated(now) + minutes
        day.ends = end
        day.lastStarted = now
        day.activeTarget = selectedApp
        var log = day.history ?? []
        log.insert(BreakLogEntry(id: UUID(), minutes: minutes, startedAt: now, endsAt: end, targetName: selectedApp), at: 0)
        day.history = Array(log.prefix(25))
        save()
        // Persist and publish the timer before talking to the notification daemon.
        Task.detached(priority: .utility) { [app = selectedApp, cooldown = cooldownMinutes] in
            await Self.scheduleEndNotification(app: app, deadline: end, minutes: minutes, cooldown: cooldown)
        }
    }

    private nonisolated static func scheduleEndNotification(app: String, deadline: Date, minutes: Int, cooldown: Int) async {
        let center = UNUserNotificationCenter.current()
        let access = await center.notificationSettings().authorizationStatus
        guard access == .authorized || access == .provisional, deadline > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(app) break ended"
        content.body = "Your \(minutes)-minute window finished. \(cooldown)-minute cooldown started."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false)
        let request = UNNotificationRequest(identifier: "lifeos.break.end", content: content, trigger: trigger)
        // Adding with the same identifier replaces an older pending alert.
        try? await center.add(request)
    }
}

struct ScreenTimePage: View {
    var isSheet: Bool = true
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var board: PhoneTasks
    @EnvironmentObject private var breaks: PersonalBreakStore
    @State private var minutes = 5
    @State private var adding = false
    @State private var addingApp = false
    @State private var newApp = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !isSheet {
                        PageTitle(brand: Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), title: "Shield")
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { tick in session(at: tick.date) }
                    taskCard
                    sessionHistoryCard
                    rulesCard
                    shortcutsGuideCard
                }.pageStyle()
            }
            .accessibilityIdentifier("personal-break-page")
            .background(Ink.paper).foregroundStyle(Ink.text)
            .navigationTitle("Screen Time").navigationBarTitleDisplayMode(.inline)
            .toolbar(isSheet ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if isSheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .sheet(isPresented: $adding) { CaptureTaskSheet() }
            .alert("Add app or site", isPresented: $addingApp) {
                TextField("e.g. Instagram", text: $newApp)
                Button("Add") {
                    breaks.addApp(newApp)
                    newApp = ""
                }
                Button("Cancel", role: .cancel) { newApp = "" }
            } message: {
                Text("Track breaks for any app or website locally without an Apple Developer account.")
            }
            .task { await board.refresh() }
        }
    }

    private var taskCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Kicker("Unlock gate").foregroundStyle(Ink.muted)
                    Text("Today’s tasks").font(.system(.title2, design: .serif))
                }
                Spacer()
                Button { adding = true } label: { Image(systemName: "plus").frame(width: 44, height: 44).background(Ink.raised, in: Circle()) }
                    .accessibilityLabel("Add today’s task").accessibilityIdentifier("screen-time-add-task")
            }
            let rows = board.tasks.filter { breaks.outstanding.contains($0.id.lastPathComponent.lowercased()) || (!$0.completed && $0.lane(on: .now) == .today) }
            ForEach(rows) { row in
                Divider()
                MobileTaskRow(task: row)
            }
            if let issue = board.issue { Text(issue).font(.footnote) }
            else if !breaks.outstanding.subtracting(rows.map { $0.id.lastPathComponent.lowercased() }).isEmpty {
                Text("A required task is missing. Reconnect its workspace or restore it from Trash on Mac, then sync.").font(.subheadline)
            } else if !board.ready { ProgressView() }
            else if rows.isEmpty {
                Label(breaks.verified ? "Today’s tasks are complete — breaks unlocked." : "Add a task for today to earn your first break.", systemImage: breaks.verified ? "checkmark.seal.fill" : "checklist")
                    .font(.subheadline)
                    .foregroundStyle(breaks.verified ? Ink.forest : Ink.muted)
                    .padding(.top, 4)
            }
        }.panel()
    }

    @ViewBuilder private var sessionHistoryCard: some View {
        let log = breaks.history(on: .now)
        if !log.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Today’s breaks").font(.system(.title2, design: .serif))
                    Spacer()
                    StatusPill(text: "\(log.count) \(log.count == 1 ? "session" : "sessions")", icon: "clock.arrow.circlepath", tint: Ink.citrus)
                }
                ForEach(log) { item in
                    Divider()
                    HStack {
                        Image(systemName: item.endsAt > .now ? "lock.open.fill" : "checkmark.circle.fill")
                            .foregroundStyle(item.endsAt > .now ? Ink.heroAccent : Ink.forest)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.targetName ?? "App") · \(ActivityStore.duration(Double(item.minutes)))").font(.subheadline.weight(.semibold))
                            Text("\(item.startedAt.formatted(date: .omitted, time: .shortened)) – \(item.endsAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        Text(item.endsAt > .now ? "Active" : "Ended")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(item.endsAt > .now ? Ink.signal : Ink.muted)
                    }
                }
            }.panel()
        }
    }

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Budget & cooldown").font(.system(.title2, design: .serif))
            HStack {
                Text("Daily break budget").font(.subheadline.weight(.medium)); Spacer()
                Picker("Daily break budget", selection: Binding(get: { breaks.budget }, set: breaks.setBudget)) {
                    ForEach(PersonalBreakStore.limits, id: \.self) { Text(ActivityStore.duration(Double($0))).tag($0) }
                }.labelsHidden().disabled(breaks.allocated(.now) > 0)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Cooldown between breaks").font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(breaks.cooldownMinutes) min").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Ink.signal)
                }
                QuickDurationChips(
                    minutes: Binding(get: { breaks.cooldownMinutes }, set: breaks.setCooldown),
                    maxMinutes: 15,
                    options: PersonalBreakStore.cooldownOptions
                )
            }
            Text("Your break budget is fixed until midnight once you start your first break.")
                .font(.footnote).foregroundStyle(Ink.muted)
        }.panel()
    }

    private var shortcutsGuideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.shield.fill").foregroundStyle(Ink.citrus)
                Text("Open LifeOS with Shortcuts").font(.headline)
            }
            Text("Set up an optional reminder to check your break budget when you open an app.")
                .font(.caption).foregroundStyle(Ink.muted)
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Open Apple Shortcuts → Automation → + → App").font(.caption)
                Text("2. Choose the apps and select Run Immediately.").font(.caption)
                Text("3. Add Open URLs with lifeos://today/shield").font(.caption).monospaced()
            }
            .foregroundStyle(Ink.text)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.raised, in: RoundedRectangle(cornerRadius: 10))
            Text("This shortcut opens LifeOS each time the selected app opens, including during a timed break.")
                .font(.caption).foregroundStyle(Ink.muted)
        }.panel()
    }

    private func session(at now: Date) -> some View {
        let used = breaks.allocated(now)
        let remaining = max(0, breaks.budget - used)
        let end = breaks.end(at: now)
        let cooldownEnd = end?.addingTimeInterval(breaks.cooldownSeconds)
        return VStack(alignment: .leading, spacing: 14) {
            if let end, end > now {
                let total = max(1, end.timeIntervalSince(breaks.activeStart(at: now) ?? end.addingTimeInterval(-300)))
                let left = max(0, end.timeIntervalSince(now))
                HStack(spacing: 16) {
                    RingGauge(progress: left / total, tint: Ink.heroAccent, track: Color.white.opacity(0.14), lineWidth: 8) {
                        Image(systemName: "lock.open.fill").font(.title3).foregroundStyle(Ink.heroAccent)
                    }.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker("Break in progress").foregroundStyle(Ink.heroAccent)
                        if let active = breaks.activeTarget(at: now) {
                            Text("\(active) break").font(.headline)
                        }
                        Text(timerInterval: now...end, countsDown: true).monospacedDigit().font(.system(.largeTitle, design: .serif))
                        Text("Ends at \(end.formatted(date: .omitted, time: .shortened)) · \(breaks.cooldownMinutes) min cooldown follows")
                            .font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                    }
                }
            } else if let cooldownEnd, remaining > 0, cooldownEnd > now {
                let left = max(0, cooldownEnd.timeIntervalSince(now))
                HStack(spacing: 16) {
                    RingGauge(progress: 1 - (left / max(1, breaks.cooldownSeconds)), tint: Ink.amber, track: Color.white.opacity(0.14), lineWidth: 8) {
                        Image(systemName: "pause.circle.fill").font(.title3).foregroundStyle(Ink.amber)
                    }.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker("Cooling down").foregroundStyle(Ink.amber)
                        Text(timerInterval: now...cooldownEnd, countsDown: true).monospacedDigit().font(.system(.largeTitle, design: .serif))
                        Text("Next break at \(cooldownEnd.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                    }
                }
            } else {
                HStack(spacing: 16) {
                    RingGauge(progress: Double(remaining) / Double(max(1, breaks.budget)), tint: Ink.heroAccent, track: Color.white.opacity(0.14), lineWidth: 8) {
                        Image(systemName: "hourglass").font(.title3).foregroundStyle(Ink.heroAccent)
                    }.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker("Break time remaining").foregroundStyle(Ink.heroAccent)
                        Text(ActivityStore.duration(Double(remaining))).font(.system(.largeTitle, design: .serif))
                        Text("\(ActivityStore.duration(Double(used))) of \(ActivityStore.duration(Double(breaks.budget))) reserved · \(breaks.cooldownMinutes) min cooldown")
                            .font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                    }
                }
                if remaining == 0 {
                    Text("Your daily budget resets at midnight.").font(.subheadline).foregroundStyle(Ink.onHero.opacity(0.85))
                } else if breaks.verified {
                    VStack(alignment: .leading, spacing: 10) {
                        Kicker("App for this break").foregroundStyle(Ink.onHero.opacity(0.7))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(breaks.apps, id: \.self) { name in
                                    let chosen = breaks.selectedApp == name
                                    Button { breaks.selectedApp = name } label: {
                                        Text(name)
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 12).frame(minHeight: 34)
                                            .foregroundStyle(chosen ? Ink.hero : Ink.onHero)
                                            .background(chosen ? Ink.heroAccent : Color.white.opacity(0.12), in: Capsule())
                                    }.buttonStyle(.plain)
                                }
                                Button { addingApp = true } label: {
                                    Label("Add", systemImage: "plus")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10).frame(minHeight: 34)
                                        .foregroundStyle(Ink.onHero)
                                        .background(Color.white.opacity(0.10), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        Kicker("Break length").foregroundStyle(Ink.onHero.opacity(0.7))
                        QuickDurationChips(minutes: $minutes, maxMinutes: remaining, onHero: true)
                        MinutesPicker(minutes: $minutes, remaining: remaining)
                        let fits = now.addingTimeInterval(Double(minutes * 60)) <= (Calendar.current.dateInterval(of: .day, for: now)?.end ?? now)
                        Button("Start \(minutes)-minute break") { Task { await breaks.start(board, minutes: minutes) } }
                            .disabled(!fits || board.busy)
                            .buttonStyle(.borderedProminent).tint(Ink.heroAccent).foregroundStyle(Ink.hero)
                        if !fits { Text("Choose fewer minutes before midnight.").font(.caption) }
                    }
                } else {
                    Text("Finish today’s tasks below to unlock your next break.").font(.subheadline).foregroundStyle(Ink.onHero.opacity(0.85))
                }
            }
        }
        .heroSurface(cornerRadius: 18)
        .environment(\.colorScheme, .dark)
    }
}
#else
struct ScreenTimePage: View {
    var isSheet: Bool = true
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
                    if !isSheet {
                        PageTitle(brand: Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), title: "Shield")
                    }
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
                    if let log = screen.policy?.history, !log.isEmpty {
                        sessionHistoryCard(log)
                    }
                    settings
                    if screen.authorized, let p = screen.policy { usage(p.plan.selection) }
                }.pageStyle()
            }
            .background(Ink.paper).foregroundStyle(Ink.text)
            .navigationTitle("Screen Time").navigationBarTitleDisplayMode(.inline)
            .toolbar(isSheet ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if isSheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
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
        let used = p?.used ?? 0
        let remaining = max(0, budget - used)
        let cooling = max(0, Int(ceil(p?.cooldown?.timeIntervalSince(now) ?? 0)))
        let cooldownTotal = max(1.0, p?.cooldownSeconds ?? 300)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Kicker("Today’s budget").foregroundStyle(Ink.heroAccent)
                Spacer()
                if let p, screen.authorized {
                    StatusPill(
                        text: p.status,
                        icon: p.window != nil ? "lock.open.fill" : (cooling > 0 ? "pause.circle.fill" : "shield.fill"),
                        tint: cooling > 0 && p.window == nil ? Ink.amber : Ink.heroAccent,
                        background: Color.white.opacity(0.12)
                    )
                }
            }

            if let p, screen.authorized, let w = p.window, w.ends > now {
                let total = max(1.0, w.ends.timeIntervalSince(w.starts))
                let left = max(0.0, w.ends.timeIntervalSince(now))
                HStack(spacing: 16) {
                    RingGauge(progress: left / total, tint: Ink.heroAccent, track: Color.white.opacity(0.14), lineWidth: 8) {
                        Image(systemName: "lock.open.fill").font(.title3).foregroundStyle(Ink.heroAccent)
                    }.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        targetLabel(w.target).font(.headline)
                        Text(timerInterval: now...w.ends, countsDown: true)
                            .monospacedDigit()
                            .font(.system(.largeTitle, design: .serif, weight: .medium))
                        Text("Relocks at \(w.ends.formatted(date: .omitted, time: .shortened)) · \(p.plan.effectiveCooldownMinutes)m cooldown follows")
                            .font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                    }
                }
            } else if let p, screen.authorized, cooling > 0, let cooldownEnd = p.cooldown {
                HStack(spacing: 16) {
                    RingGauge(progress: 1 - (Double(cooling) / cooldownTotal), tint: Ink.amber, track: Color.white.opacity(0.14), lineWidth: 8) {
                        Image(systemName: "pause.circle.fill").font(.title3).foregroundStyle(Ink.amber)
                    }.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker("Cooling down").foregroundStyle(Ink.amber)
                        Text(timerInterval: now...cooldownEnd, countsDown: true)
                            .monospacedDigit()
                            .font(.system(.largeTitle, design: .serif, weight: .medium))
                        Text("Next unblock ready at \(cooldownEnd.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                    }
                }
            } else {
                HStack(spacing: 16) {
                    RingGauge(progress: Double(remaining) / Double(max(1, budget)), tint: Ink.heroAccent, track: Color.white.opacity(0.14), lineWidth: 8) {
                        Image(systemName: "hourglass").font(.title3).foregroundStyle(Ink.heroAccent)
                    }.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ActivityStore.duration(Double(remaining))).font(.system(.largeTitle, design: .serif, weight: .medium))
                        Text("Left of \(ActivityStore.duration(Double(budget))) today").font(.subheadline).foregroundStyle(Ink.onHero.opacity(0.8))
                        Text(screen.authorized ? (p?.status ?? "Choose what to protect") : "Screen Time disconnected")
                            .font(.headline)
                        if let p, screen.authorized {
                            if p.used >= budget {
                                Text("Your budget resets at midnight.").font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                            } else if !p.verified {
                                Text("Finish your Today tasks to unlock apps.").font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                            } else {
                                Text("\(p.plan.effectiveCooldownMinutes)m cooldown between sessions").font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                            }
                        } else {
                            Text("Choose your apps, finish your tasks, then unlock one app at a time.")
                                .font(.caption).foregroundStyle(Ink.onHero.opacity(0.78))
                        }
                    }
                }
                if let p, screen.authorized {
                    ProgressView(value: Double(min(max(0, p.used), budget)), total: Double(max(1, budget)))
                        .tint(Ink.heroAccent)
                        .accessibilityLabel("Reserved screen time")
                        .accessibilityValue("\(p.used) of \(budget) minutes")
                }
            }
        }
        .font(.subheadline)
        .heroSurface(cornerRadius: 18)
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
        let remaining = max(1, p.limit - p.used)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Kicker("One app at a time").foregroundStyle(Ink.muted)
                Text("Timed unblock").font(.system(.title2, design: .serif))
            }
            Menu {
                ForEach(options, id: \.self) { item in Button { screen.chosen = item } label: { targetLabel(item) } }
                if !s.categoryTokens.isEmpty {
                    Button("Choose an app or website in a blocked category") { single = FamilyActivitySelection(); pickingOne = true }
                }
            } label: {
                HStack {
                    if let target { targetLabel(target) } else { Text("Choose an app or website") }
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Ink.raised, in: RoundedRectangle(cornerRadius: 12))
            }
            QuickDurationChips(minutes: $minutes, maxMinutes: remaining)
            MinutesPicker(minutes: $minutes, remaining: remaining)
            Button("Unlock for \(minutes) min") {
                if let target { Task { await screen.start(target: target, minutes: minutes, board: board) } }
            }.buttonStyle(SolidButton()).disabled(target == nil || screen.starting || board.busy)
            Text("Starts immediately. A \(p.plan.effectiveCooldownMinutes)-minute cooldown begins when access ends.")
                .font(.footnote).foregroundStyle(Ink.muted)
        }.panel()
    }

    private func sessionHistoryCard(_ log: [UnblockRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Today’s unblocks").font(.system(.title2, design: .serif))
                Spacer()
                StatusPill(text: "\(log.count) \(log.count == 1 ? "session" : "sessions")", icon: "clock.arrow.circlepath", tint: Ink.citrus)
            }
            ForEach(log) { item in
                Divider()
                HStack {
                    Image(systemName: item.endsAt > .now ? "lock.open.fill" : (item.isWebsite ? "globe" : "app.badge.checkmark"))
                        .foregroundStyle(item.endsAt > .now ? Ink.signal : Ink.forest)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(ActivityStore.duration(Double(item.minutes))) unblock").font(.subheadline.weight(.semibold))
                        Text("\(item.startedAt.formatted(date: .omitted, time: .shortened)) – \(item.endsAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(Ink.muted)
                    }
                    Spacer()
                    Text(item.endsAt > .now ? "Active" : "Relocked")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.endsAt > .now ? Ink.signal : Ink.muted)
                }
            }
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
                PillSegmentedBar(title: "Day", options: Calendar.current.shortWeekdaySymbols.enumerated().map { ($0.element, $0.offset) }, selection: $weekday)
                Picker("Daily budget", selection: $draft.budgets[weekday]) {
                    ForEach(ScreenPlan.limits, id: \.self) { Text(ActivityStore.duration(Double($0))).tag($0) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Cooldown between unblocks").font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(draft.effectiveCooldownMinutes) min").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Ink.signal)
                    }
                    QuickDurationChips(
                        minutes: Binding(
                            get: { draft.effectiveCooldownMinutes },
                            set: { draft.cooldownMinutes = $0 }
                        ),
                        maxMinutes: 15,
                        options: ScreenPlan.cooldownOptions
                    )
                }
                if p != nil { Text("Edits take effect from tomorrow. Today’s protection stays active.").font(.footnote) }
                Button(p == nil ? "Start protection" : "Save for tomorrow") {
                    screen.save(draft, board: board)
                    editing = screen.issue != nil
                }.buttonStyle(SolidButton()).disabled(draft.count == 0 || !screen.authorized)
            } else if let p {
                Text("\(p.plan.count) selected · \(p.plan.effectiveCooldownMinutes) min cooldown · Midnight reset").font(.subheadline)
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
            PillSegmentedBar(title: "Usage period", options: [("Today", 0), ("This week", 1), ("Last week", 2)], selection: $period)
            DeviceActivityReport(.init("LifeOS selected usage"), filter: filter).frame(height: 250)
        }.panel()
    }
}
#endif
