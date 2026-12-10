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
    private let local: URL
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
                result.rows.sort { ($0.created, $0.id.path) > ($1.created, $1.id.path) }
                return result
            }.value
            tasks = snapshot.rows
            ready = true
            issue = snapshot.notice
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
    func update(_ task: WorkspaceTask, _ edit: WorkspaceTaskEdit) async {
        let source = task.id.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
        _ = await mutate(localOnly: source == local.standardizedFileURL) { root in
            guard root.standardizedFileURL == source else { throw TaskFileError.changed }
            try WorkspaceTaskFile.edit(task, edit)
        }
    }
    func today(on day: Date) -> [WorkspaceTask] { tasks.filter { !$0.completed && $0.lane(on: day) == .today } }
}

struct MobileTaskRow: View {
    @EnvironmentObject var board: PhoneTasks
    let task: WorkspaceTask
    @State private var editing = false
    @State private var confirmDelete = false
    var body: some View {
        HStack(alignment: .center, spacing: 4) {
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
                if !task.folder.isEmpty { Text(task.folder).font(.caption).foregroundStyle(Ink.muted) }
                if let date = task.date {
                    let overdue = !task.completed && (task.allDay ? Calendar.current.startOfDay(for: date) < Calendar.current.startOfDay(for: .now) : date < .now)
                    Label("Due " + date.formatted(date: .abbreviated, time: task.allDay ? .omitted : .shortened), systemImage: "calendar")
                        .font(.caption).foregroundStyle(overdue ? Ink.signal : Ink.muted)
                }
            }.padding(.vertical, 5)
            Spacer(minLength: 4)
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
    @Environment(\.dismiss) var dismiss
    let task: WorkspaceTask
    @State private var title: String
    @State private var due: Bool
    @State private var allDay: Bool
    @State private var date: Date
    init(task:WorkspaceTask) {
        self.task = task
        _title = State(initialValue:task.title); _due = State(initialValue:task.date != nil)
        _allDay = State(initialValue:task.allDay); _date = State(initialValue:task.date ?? .now)
    }
    var body: some View {
        NavigationStack { Form {
            TextField("Task title",text:$title)
            Toggle("Due date",isOn:$due)
            if due { Toggle("All day",isOn:$allDay); DatePicker("Due",selection:$date,displayedComponents:allDay ? [.date] : [.date,.hourAndMinute]) }
        }.navigationTitle("Edit task").toolbar {
            ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement:.confirmationAction) { Button("Save") { Task {
                await board.update(task,.details(title,due ? (allDay ? Calendar.current.startOfDay(for:date) : date) : nil,due && allDay))
                if board.issue == nil { dismiss() }
            } }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || board.busy) }
        } }
    }
}

struct MobileTaskBoard: View {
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
                        if typeSize.isAccessibilitySize { ScreenTimeLink().labelStyle(.iconOnly) } else { ScreenTimeLink() }
                    }
                    Picker("Planning lane", selection: Binding(
                        get: { done ? "Done" : lane.rawValue },
                        set: { value in
                            done = value == "Done"
                            if let pick = PlanningLane(rawValue: value) { lane = pick }
                        }
                    )) {
                        Text("Today").tag("Today")
                        Text("Week").tag("This week")
                        Text("Backlog").tag("Backlog")
                        Text("Done").tag("Done")
                    }.pickerStyle(.segmented)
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
