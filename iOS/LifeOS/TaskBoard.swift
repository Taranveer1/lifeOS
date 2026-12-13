import SwiftUI
import UniformTypeIdentifiers

@MainActor final class PhoneTasks: ObservableObject {
    @Published private(set) var tasks: [WorkspaceTask] = []
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var linked: String?
    @Published var issue: String?
    var didRefresh: ((PhoneTasks) -> Void)?
    lazy var mirror = TaskReminderBridge(defaults: defaults)
    let local: URL
    private let defaults: UserDefaults
    private let bookmarkKey = "LifeOS.workspace.bookmark"

    convenience init() {
        var root = URL.applicationSupportDirectory
        var prefs = UserDefaults.standard
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["SAVOR_UI_TEST"], let id = UUID(uuidString: value) {
            root = FileManager.default.temporaryDirectory.appending(path: id.uuidString)
            prefs = UserDefaults(suiteName: id.uuidString)!
        }
        #endif
        self.init(local: root.appending(path: "LifeOS Tasks", directoryHint: .isDirectory), defaults: prefs)
    }
    init(local: URL, defaults: UserDefaults) {
        self.local = local
        self.defaults = defaults
        linked = defaults.string(forKey: "LifeOS.workspace.name")
    }

    private nonisolated static func scoped<T>(_ bookmark: Data, _ operation: (URL) throws -> T) throws -> T {
        var stale = false
        let root = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        return try operation(root)
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false; didRefresh?(self) }
        let local = local, bookmark = defaults.data(forKey: bookmarkKey)
        do {
            try FileManager.default.createDirectory(at:local.appending(path:"Items"),withIntermediateDirectories:true)
            if mirror.enabled {
                var stale = false
                let scoped = try bookmark.map { try URL(resolvingBookmarkData:$0,options:[.withoutUI],relativeTo:nil,bookmarkDataIsStale:&stale) }
                let access = scoped?.startAccessingSecurityScopedResource() ?? false
                defer { if access { scoped?.stopAccessingSecurityScopedResource() } }
                await mirror.sync(roots:scoped.map { [$0,local] } ?? [local])
            }
            let oldEstimates = mirror.remainingLegacyEstimates()
            let oldOrder = mirror.legacyOrder
            let snapshot = try await Task.detached {
                try FileManager.default.createDirectory(at: local.appending(path: "Items"), withIntermediateDirectories: true)
                var result = try WorkspaceTaskFile.snapshot(local)
                if let bookmark {
                    do {
                        let remote = try Self.scoped(bookmark, WorkspaceTaskFile.snapshot)
                        let sharedKeys = Set(remote.rows.map { $0.id.lastPathComponent })
                        result.rows.removeAll { sharedKeys.contains($0.id.lastPathComponent) }
                        result.rows += remote.rows
                        result.notice = remote.notice ?? result.notice
                    } catch { result.notice = error.localizedDescription }
                }
                for index in result.rows.indices {
                    let name = result.rows[index].id.lastPathComponent
                    if result.rows[index].estimatedMinutes == nil {
                        result.rows[index].estimatedMinutes = oldEstimates[name]
                    }
                    if result.rows[index].boardRank == nil, let position = oldOrder.firstIndex(of: name) {
                        result.rows[index].boardRank = TaskOrder.value(rank: nil, created: result.rows[index].created, legacyIndex: position)
                    }
                }
                result.rows.sort {
                    (TaskOrder.value(rank: $0.boardRank, created: $0.created), $0.id.lastPathComponent) <
                    (TaskOrder.value(rank: $1.boardRank, created: $1.created), $1.id.lastPathComponent)
                }
                return result
            }.value
            tasks = snapshot.rows
            ready = true
            issue = snapshot.notice ?? (mirror.enabled ? mirror.issue : nil)
        } catch { issue = error.localizedDescription }
    }

    func connect(_ url: URL) async {
        guard !busy else { return }
        busy = true
        do {
            let data = try await Task.detached {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                _ = try WorkspaceTaskFile.snapshot(url)
                return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            }.value
            defaults.set(data, forKey: bookmarkKey)
            defaults.set(url.lastPathComponent, forKey: "LifeOS.workspace.name")
            linked = url.lastPathComponent
        } catch { issue = error.localizedDescription; busy = false; return }
        busy = false
        await refresh()
    }
    func disconnect() async {
        guard !busy else { return }
        defaults.removeObject(forKey: bookmarkKey)
        defaults.removeObject(forKey: "LifeOS.workspace.name")
        linked = nil
        tasks = tasks.filter { $0.id.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == local.standardizedFileURL }
        await refresh()
    }
    private func mutate(localOnly: Bool = false, operation: @escaping @Sendable (URL) throws -> Void) async -> Bool {
        guard !busy else { return false }
        busy = true
        let local = local, bookmark = localOnly ? nil : defaults.data(forKey: bookmarkKey)
        do {
            try await Task.detached {
                if let bookmark { try Self.scoped(bookmark, operation) }
                else {
                    try FileManager.default.createDirectory(at: local.appending(path: "Items"), withIntermediateDirectories: true)
                    try operation(local)
                }
            }.value
        } catch {
            busy = false
            await refresh()
            issue = error.localizedDescription
            return false
        }
        busy = false
        await refresh()
        return true
    }
    func add(_ title: String, to lane: PlanningLane) async -> Bool {
        await mutate { try WorkspaceTaskFile.create(title: title, lane: lane, root: $0) }
    }
    @discardableResult func update(_ task: WorkspaceTask, _ edit: WorkspaceTaskEdit) async -> Bool {
        let source = task.id.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
        return await mutate(localOnly: source == local.standardizedFileURL) { root in
            guard root.standardizedFileURL == source else { throw TaskFileError.changed }
            try WorkspaceTaskFile.edit(task, edit)
        }
    }
    func restore(_ archive: PersonalBackup, journal: Journal) async throws {
        guard !busy else { throw TaskFileError.changed }
        busy = true
        do {
            try archive.validate()
            if mirror.enabled { mirror.pause() }
            try archive.installMissingTasks(in: local) {
                try journal.restore(archive.journal)
                mirror.legacyEstimates = archive.journal.estimates ?? [:]
                mirror.legacyOrder = archive.journal.taskOrder ?? []
            }
        } catch { busy = false; throw error }
        busy = false
        await refresh()
    }

    func today(on day: Date) -> [WorkspaceTask] { tasks.filter { !$0.completed && $0.lane(on: day) == .today } }
}

struct MobileTaskRow: View {
    @EnvironmentObject var board: PhoneTasks
    @EnvironmentObject var journal: Journal
    let task: WorkspaceTask
    @State private var editing = false
    @State private var confirmDelete = false
    var body: some View {
        let key = task.id.lastPathComponent
        let estimate = journal.minutes(for: task)
        let isFocusing = journal.data.focusTimer?.key == key
        HStack(alignment: .center, spacing: 6) {
            Button { Task { await board.update(task, .complete(!task.completed)) } } label: {
                Image(systemName: task.completed ? "checkmark.circle.fill" : task.writable ? "circle" : "lock.circle")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(task.completed ? Ink.forest : Ink.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!task.writable || board.busy)
                .accessibilityLabel((task.completed ? "Reopen " : "Complete ") + task.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.body.weight(.medium)).strikethrough(task.completed)
                    .foregroundStyle(task.completed ? Ink.muted : Ink.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if !task.completed {
                        Text(ActivityStore.duration(Double(estimate)))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isFocusing ? Ink.paper : Ink.muted)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(isFocusing ? Ink.signal : Ink.raised, in: Capsule())
                    }
                    if !task.folder.isEmpty { Text(task.folder).font(.caption).foregroundStyle(Ink.muted) }
                    if let date = task.date {
                        let overdue = !task.completed && (task.allDay ? Calendar.current.startOfDay(for: date) < Calendar.current.startOfDay(for: .now) : date < .now)
                        Label("Due " + date.formatted(date: .abbreviated, time: task.allDay ? .omitted : .shortened), systemImage: "calendar")
                            .font(.caption).foregroundStyle(overdue ? Ink.signal : Ink.muted)
                    }
                }
            }.padding(.vertical, 5)
            Spacer(minLength: 4)
            if !task.completed && !isFocusing {
                Button {
                    journal.change {
                        $0.startFocus(key: key, title: task.title, minutes: estimate)
                    }
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Ink.signal)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Focus on " + task.title)
            }
            if task.writable {
                Menu {
                    Button("Edit task", systemImage: "pencil") { editing = true }
                    Section {
                        ForEach(PlanningLane.allCases, id: \.rawValue) { lane in
                            Button("Move to " + lane.rawValue) { Task { await board.update(task, .move(lane)) } }
                                .accessibilityIdentifier("move-to-" + lane.rawValue)
                        }
                    }
                    Button("Delete task", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.medium)).foregroundStyle(Ink.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Move " + task.title).disabled(board.busy)
            }
        }.sheet(isPresented: $editing) { PhoneTaskEditor(task: task) }
        .confirmationDialog("Delete this task?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await board.update(task, .delete) } }
        }
    }
}

private struct PhoneTaskEditor: View {
    @EnvironmentObject var board: PhoneTasks
    @EnvironmentObject var journal: Journal
    @Environment(\.dismiss) var dismiss
    let task: WorkspaceTask
    @State private var title: String
    @State private var due: Bool
    @State private var allDay: Bool
    @State private var date: Date
    @State private var lane: PlanningLane
    @State private var estimate: Int = 25
    @State private var saving = false
    @State private var failure: String?
    @State private var initialEstimate: Int?
    @State private var didLoad = false
    init(task:WorkspaceTask) {
        self.task = task
        _title = State(initialValue:task.title); _due = State(initialValue:task.date != nil)
        _allDay = State(initialValue:task.allDay); _date = State(initialValue:task.date ?? .now)
        _lane = State(initialValue: task.lane(on: .now))
    }
    var body: some View {
        NavigationStack { Form {
            Section("Task") {
                TextField("Task title",text:$title)
                Picker("Lane", selection: $lane) {
                    ForEach(PlanningLane.allCases, id: \.rawValue) { Text($0.rawValue).tag($0) }
                }
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            Section("Estimate") {
                QuickDurationChips(minutes: $estimate, maxMinutes: 60, options: [10, 15, 25, 45, 60])
                Stepper(ActivityStore.duration(Double(estimate)), value: $estimate, in: 1...max(180, estimate), step: 5)
            }
            Section("Schedule") {
                Toggle("Due date",isOn:$due)
                if due { Toggle("All day",isOn:$allDay); DatePicker("Due",selection:$date,displayedComponents:allDay ? [.date] : [.date,.hourAndMinute]) }
            }
            if !task.completed && journal.data.focusTimer?.key != task.id.lastPathComponent {
                Section {
                    Button { save(start: true) } label: {
                        Label("Start focus · \(ActivityStore.duration(Double(estimate)))", systemImage: "play.fill")
                    }.disabled(unavailable)
                }
            }
        }.navigationTitle("Edit task").onAppear {
            guard !didLoad else { return }
            didLoad = true
            initialEstimate = task.estimatedMinutes
            estimate = journal.minutes(for: task)
        }.toolbar {
            ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            ToolbarItem(placement:.confirmationAction) {
                Button("Save") { save(start: false) }.disabled(unavailable)
            }
        }.interactiveDismissDisabled(saving) }
    }

    private var unavailable: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || board.busy || saving
    }
    private func save(start: Bool) {
        guard !unavailable else { return }
        saving = true
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = due ? (allDay ? Calendar.current.startOfDay(for: date) : date) : nil
        let edit = WorkspaceTaskEdit.save(title: name, date: value, allDay: due && allDay,
            lane: lane == task.lane(on: .now) ? nil : lane,
            estimate: estimate == 25 && initialEstimate == nil ? nil : estimate)
        Task {
            defer { saving = false }
            guard await board.update(task, edit) else {
                failure = board.issue ?? "Save failed. Please retry."
                return
            }
            if start && !journal.change({ $0.startFocus(key: task.id.lastPathComponent, title: name, minutes: estimate) }) {
                failure = "Task saved. The timer could not start. Check storage and start it from the board."
                return
            }
            dismiss()
        }
    }
}

struct MobileTaskBoard: View {
    let openShield: () -> Void
    @EnvironmentObject var board: PhoneTasks
    @State private var lane: PlanningLane = .today
    @State private var done = false
    @State private var selecting = false
    @State private var composing = false
    @State private var source = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tick in
            let rows = board.tasks.filter { done ? $0.completed : !$0.completed && $0.lane(on: tick.date) == lane }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Text("Task board").font(.system(.title2, design: .serif).weight(.medium))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if typeSize.isAccessibilitySize { ScreenTimeLink(action: openShield).labelStyle(.iconOnly) } else { ScreenTimeLink(action: openShield) }
                    }
                    PillSegmentedBar(
                        title: "Planning lane",
                        options: [("Today", "Today"), ("Week", "This week"), ("Backlog", "Backlog"), ("Done", "Done")],
                        selection: Binding(
                            get: { done ? "Done" : lane.rawValue },
                            set: { value in
                                done = value == "Done"
                                if let pick = PlanningLane(rawValue: value) { lane = pick }
                            }
                        )
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            if board.ready && board.issue == nil {
                                Kicker("\(rows.count) " + (rows.count == 1 ? "task" : "tasks"))
                                    .foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Button {
                                composing = true
                            } label: {
                                Label("Add task", systemImage: "plus").font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
                                    .foregroundStyle(Ink.paper).background(Ink.text, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                        if let issue = board.issue {
                            Label(issue, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Ink.muted)
                        }
                        if !rows.isEmpty {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(rows) { item in
                                    Divider()
                                    MobileTaskRow(task: item)
                                }
                            }
                        } else if board.ready && board.issue == nil {
                            Divider().padding(.vertical, 6)
                            Text(done ? "Completed tasks will appear here." : "No tasks in this lane.")
                                .font(.subheadline).foregroundStyle(Ink.muted).padding(.vertical, 8)
                        } else if board.busy { ProgressView() }
                    }.panel()
                    Button { source = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder")
                            Text(board.linked.map { "Workspace · " + $0 } ?? "Connect Mac workspace")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }.foregroundStyle(Ink.muted).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Task workspace")
                        .accessibilityValue(board.linked ?? "On My iPhone")
                }.pageStyle()
            }
        }.background(Ink.paper).foregroundStyle(Ink.text).refreshable { await board.refresh() }
        .sheet(isPresented: $composing) { CaptureTaskSheet(initial: done ? .today : lane) }
        .sheet(isPresented: $source) {
            NavigationStack {
                Form {
                    Section("iCloud Reminders") { PhoneSyncControl(bridge:board.mirror) }
                    Section("Folder connection") {
                        Text(board.linked ?? "On My iPhone")
                        Text("For an existing folder connection, choose the workspace containing Items. iCloud Reminders also includes earlier phone-only tasks.").font(.footnote)
                        Button(board.linked == nil ? "Choose workspace folder" : "Change workspace folder") { selecting = true }
                        if board.linked != nil { Button("Disconnect folder") { Task { await board.disconnect() } } }
                    }.disabled(board.busy)
                    if let issue = board.issue { Text(issue) }
                }.navigationTitle("Workspace").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { source = false } }
                .fileImporter(isPresented: $selecting, allowedContentTypes: [.folder]) { result in
                    switch result {
                    case .success(let url): Task { await board.connect(url) }
                    case .failure(let error): if (error as NSError).code != NSUserCancelledError { board.issue = error.localizedDescription }
                    }
                }
            }.presentationDetents([.medium, .large])
        }
    }
}

struct CaptureTaskSheet: View {
    @EnvironmentObject private var board: PhoneTasks
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var lane: PlanningLane
    @FocusState private var typing: Bool
    init(initial: PlanningLane = .today) { _lane = State(initialValue: initial) }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Task title", text: $title).focused($typing).onSubmit(save)
                Picker("Plan for", selection: $lane) {
                    ForEach(PlanningLane.allCases, id: \.rawValue) { Text($0.rawValue).tag($0) }
                }
                if let issue = board.issue { Text(issue).font(.footnote) }
            }.navigationTitle("New task").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: save).disabled(board.busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }.onAppear { typing = true }
        }.presentationDetents([.medium, .large])
    }
    private func save() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { if await board.add(title, to: lane) { dismiss() } }
    }
}
