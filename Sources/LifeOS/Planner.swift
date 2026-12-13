import AppKit
import Combine
import CryptoKit
import EventKit
import SwiftUI

struct Editor: Identifiable {
    var id = UUID()
    var item: Item
    var original: Item?
}
@MainActor final class Planner: ObservableObject {
    @Published private(set) var archivedItems: [Item] = []
    @Published private(set) var boardPriority: [UUID] = []
    func orderValue(_ task: Item) -> Double {
        TaskOrder.value(rank: task.boardRank, created: task.created, legacyIndex: boardPriority.firstIndex(of: task.id))
    }

    private func rankTask(_ id: UUID, at rank: Double) {
        guard let workspace, var task = storedRecord(id: id), !task.deleted, !task.readOnly,
              task.apple == nil, task.remote == nil else {
            boardPriority = [id] + boardPriority.filter { $0 != id }
            defaults.set(boardPriority.map(\.uuidString), forKey: "board.priority")
            return
        }
        task.boardRank = rank
        do { try workspace.write(task); reloadDisk() }
        catch { message = error.localizedDescription }
    }

    func placeOnBoard(_ id: UUID, before target: UUID, in ordered: [Item]) {
        let others = ordered.filter { $0.id != id }
        guard let index = others.firstIndex(where: { $0.id == target }) else { return }
        let prior = index > 0 ? orderValue(others[index - 1]) : nil
        rankTask(id, at: TaskOrder.before(orderValue(others[index]), after: prior))
    }

    func prioritizeOnBoard(_ id: UUID) {
        rankTask(id, at: (boardTasks().first.map(orderValue) ?? 0) - 1)
    }

    func boardTasks(in folder: String? = nil) -> [Item] {
        let ranks = Dictionary(boardPriority.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        func key(_ item: Item) -> (Double, String) {
            (TaskOrder.value(rank: item.boardRank, created: item.created, legacyIndex: ranks[item.id]), item.id.uuidString)
        }
        return active.filter { $0.kind == .task && (folder == nil || $0.folder == folder) }.sorted { key($0) < key($1) }
    }

    func restoreMetadata(_ metadata: ArchiveMetadata) {
        focus.mergeHistory(metadata.sessions)
        var seen = Set(boardPriority)
        boardPriority += metadata.priority.filter { seen.insert($0).inserted }
        defaults.set(boardPriority.map(\.uuidString), forKey: "board.priority")
    }

    @Published var page: Page = .today
    @Published var day = Date()
    @Published var selection: UUID?
    @Published private(set) var lastCreatedTaskID: UUID?
    @Published var showSidebar = true
    @Published var upcomingBoard = false {
        didSet { defaults.set(upcomingBoard, forKey: "upcoming.board") }
    }
    @Published var showRail = false
    @Published var reviewingFollowUps = false
    @Published var importing = false
    @Published var rail: Rail = .queue
    enum Rail { case queue, assistant, inbox, details }
    let chat = PlannerChat()
    lazy var outboundHooks = OutboundWebhooks(defaults: defaults)
    lazy var taskMirror = TaskReminderBridge(defaults: defaults)
    lazy var focus = FocusTimer(defaults: defaults)
    @Published private(set) var topBarTaskID: UUID?

    func toggleTopBarTask(_ task: Item) {
        if topBarTaskID == task.id {
            setTopBarTask(nil)
        } else if let current = items.first(where: { $0.id == task.id }),
                  current.kind == .task, !current.completed, !current.deleted {
            setTopBarTask(current.id)
        }
    }

    private func setTopBarTask(_ id: UUID?) {
        topBarTaskID = id
        defaults.set(id?.uuidString, forKey: "topBar.taskID")
    }

    private var railHistory: [(Rail, Bool, UUID?)] = []
    var compactWorkspace = false
    var dragItemID: UUID?
    func dragProvider(_ item: Item) -> NSItemProvider {
        dragItemID = item.id
        return NSItemProvider(object: item.id.uuidString as NSString)
    }
    @Published var focusedQueueTaskID: UUID?
    @Published var bookingReceipt: Item?

    func openRail(_ value: Rail) {
        connections = false
        if rail != value || !showRail {
            railHistory.append((rail, showRail, selection))
        }
        rail = value
        showRail = true
    }

    func closeRail() {
        if let previous = railHistory.popLast() {
            rail = previous.0
            showRail = previous.1
            selection = previous.0 == .details ? previous.2 : nil
        } else {
            showRail = false
            selection = nil
        }
    }

    func closeDetails() { closeRail() }

    func resizeWorkspace(compact: Bool) {
        guard compact != compactWorkspace else { return }
        compactWorkspace = compact
        if compact && rail == .queue { showRail = false }
    }
    @Published var boardList: String?
    @Published var backlogCapture = false
    @Published var capture = false
    @Published private var history: [(before: Item?, after: Item, planOnly: Bool)] = []
    var canUndoEdit: Bool { !history.isEmpty }
    private typealias EditChange = (before: Item?, after: Item, planOnly: Bool)
    @Published private var redoStack: [(change: EditChange, baseline: Item)] = []
    var canRedoEdit: Bool { !redoStack.isEmpty }
    private var undoing = false

    private func recordChange(_ change: EditChange) {
        history.append(change)
        redoStack.removeAll()
    }
    @Published var settingsTab = "Apple & iCloud"
    @Published var connections = false
    @Published var scheduling: ScheduleRequest?
    @Published var reviewing = false
    @Published private(set) var lastRefresh: [String:Date] = [:]
    @Published private(set) var captureListID: String?
    @Published private(set) var recoveredNotes: [RecoveredNote] = []
    @Published var integrationErrors: [String:String] = [:]
    @Published var editor: Editor?
    @Published var message: String?
    @Published var layout: Layout = .list
    @Published var search = ""
    @Published private(set) var folderNames: [String] = []
    @Published private(set) var tagNames: [String] = []
    @Published var savedViews: [SavedView] = []
    @Published private(set) var items: [Item] = []
    @Published private(set) var sources: [AppleService: [SourceList]] = [:]
    @Published private(set) var selectedSources: [AppleService: Set<String>] = [:]
    @Published private(set) var destinations: [AppleService: String] = [:]
    @Published private(set) var calendarPlanSyncEnabled = false
    @Published private(set) var calendarPlanSyncStatus = "Paused"
    private var calendarPublicationTask: Task<Void, Never>?
    private var calendarInputsLoaded = false
    private var confirmedReminderLists: Set<String> = []
    @Published private(set) var busy = false
    @Published private(set) var workspacePath = ""
    let apple: AppleServing
    private(set) var workspace: Workspace?
    var listGroups: [Item] { disk.filter { !$0.deleted && $0.groupType == "Folder" } }
    private var diskGeneration: UInt64 = 0
    private var pollingDisk = false
    private var disk: [Item] = [] { didSet { diskGeneration &+= 1 } }
    var nutritionRecords: [Item] { disk.filter { $0.grocery != nil || $0.workout != nil || $0.meal != nil || $0.foodEntry != nil || $0.nutrientGoals != nil } }
    func storedRecord(id: UUID) -> Item? { disk.first { $0.id == id } }
    private var external: [Item] = []
    private var unconfirmedReminders: Set<String> = []
    private var observers: [AnyCancellable] = []
    @Published var pendingListInvitation: String?
    var syncingLists = false
    private var refreshTask: Task<Void, Never>?
    private var backStack: [Page] = []
    private var forwardStack: [Page] = []
    private var scopedURL: URL?
    let fixture: Bool
    let defaults: UserDefaults
    let demo: Bool
    var selected: Item? { items.first { $0.id == selection } }
    var title: String {
        if case .saved(let id) = page { return savedViews.first { $0.id == id }?.name ?? "View" }
        if case .collection(let id) = page { return active.first { $0.id == id }?.title ?? "Collection" }
        return page.label
    }

    private let appleServices: [AppleService]

    init(demo: Bool = false, directory: URL? = nil, appleService: AppleServing? = nil, appleServices: [AppleService] = [.calendar], examples: Bool = true, initialPage: Page = .today) {
        page = initialPage
        self.appleServices = appleServices
        self.fixture = appleService != nil
        self.apple = appleService ?? ApplePlanner()
        self.demo = demo
        if demo {
            let key = directory?.standardizedFileURL.path ?? UUID().uuidString
            let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
            defaults = UserDefaults(suiteName: "LifeOS.Preview." + digest)!
        } else { defaults = .standard }
        boardPriority = (defaults.stringArray(forKey: "board.priority") ?? []).compactMap(UUID.init(uuidString:))
        topBarTaskID = defaults.string(forKey: "topBar.taskID").flatMap(UUID.init(uuidString:))
        calendarPlanSyncEnabled = defaults.bool(forKey: "calendar.plan.publish")
        if calendarPlanSyncEnabled { calendarPlanSyncStatus = "Waiting for Apple Calendar" }
        upcomingBoard = defaults.bool(forKey: "upcoming.board")
        for service in Connector.allCases { lastRefresh[service.rawValue] = defaults.object(forKey:"lastSync." + service.rawValue) as? Date }
        captureListID = appleServices.contains(.reminders) ? defaults.string(forKey:"inbox.captureList") : nil
        do {
            let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LifeOS")
            var target = base
            if !demo, let data = defaults.data(forKey: "workspace.bookmark") {
                var stale = false
                let saved = try URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
                if saved.startAccessingSecurityScopedResource() { scopedURL = saved }
                target = saved
                if stale { defaults.set(try saved.bookmarkData(), forKey: "workspace.bookmark") }
            }
            workspace = try Workspace(target)
            workspacePath = target.path
            if demo, examples, try workspace!.read().isEmpty { for item in Self.examples() { try workspace!.write(item) } }
            reloadDisk()
        } catch { message = error.localizedDescription }

        guard !demo || appleService != nil else { return }
        for service in appleServices {
            selectedSources[service] = Set(defaults.stringArray(forKey: "selected." + service.rawValue) ?? [])
            destinations[service] = defaults.string(forKey: "default." + service.rawValue)
        }
        for name in [Notification.Name.EKEventStoreChanged, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &observers)
        }
        Timer.publish(every: 15, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task {
                guard let self else { return }
                if !self.demo, let url = self.workspace?.url { await self.taskMirror.sync(roots:[url]) }
                await self.pollWorkspace()
                if !self.demo { await self.syncSharedLists() }
            }
        }.store(in: &observers)
        if !demo {
            Timer.publish(every: 300, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.syncConnections() }.store(in: &observers)
        }
        refresh()
    }
    private func syncConnections() {
        Task {
            for service in Connector.allCases where defaults.bool(forKey:"connection.auto." + service.rawValue) {
                let scope = defaults.string(forKey:service == .obsidian ? "vault.path" : "connection.scope." + service.rawValue) ?? ""
                do { _ = try await ConnectorSync.synchronize(service,scope:scope,planner:self); didRefresh(service.rawValue) }
                catch { integrationErrors[service.rawValue] = error.localizedDescription }
            }
        }
    }
    static func examples() -> [Item] {
        let cal = Calendar.current
        func time(_ hour: Int) -> Date { cal.date(bySettingHour: hour, minute: 0, second: 0, of: .now)! }
        return [
            Item(kind: .task, title: "Read the launch brief", date: time(9), completed: true, folder: "Work"),
            Item(kind: .task, title: "Reply to Anna about the kickoff", date: time(16), priority: 1, estimatedMinutes: 10, folder: "Work", tags: ["Work"]),
            Item(kind: .task, title: "Review the first prototype", date: time(17), estimatedMinutes: 20, folder: "Work", tags: ["Design"]),
            Item(kind: .event, title: "Design review · Anna", date: time(10), end: time(11)),
            Item(kind: .event, title: "Dinner with Pete", date: time(19), end: time(20)),
            Item(kind: .note, title: "Product launch plan", body: "# Launch\nReview open tasks before Friday.", folder: "Work", starred: true),
            Item(kind: .task, title: "Pick a trail for Saturday", estimatedMinutes: 15, folder: "Personal", tags: ["Ideas"])
        ]
    }

    func reloadDisk() {
        guard let workspace else { return }
        diskGeneration &+= 1
        do {
            try applyDisk(workspace.read(), recovered: workspace.recoveredNotes(), workspace: workspace)
        } catch { message = error.localizedDescription }
    }

    func pollWorkspace() async {
        Task { await outboundHooks.flush() }
        guard let workspace, !pollingDisk else { return }
        pollingDisk = true
        defer { pollingDisk = false }
        let generation = diskGeneration
        do {
            let (records, recovered) = try await Task.detached(priority: .utility) {
                (try workspace.read(), try workspace.recoveredNotes())
            }.value
            // Local writes and explicit refreshes take precedence over a slow iCloud read.
            guard self.workspace?.url == workspace.url, generation == diskGeneration else { return }
            try applyDisk(records, recovered: recovered, workspace: workspace)
        } catch {
            if self.workspace?.url == workspace.url, generation == diskGeneration { message = error.localizedDescription }
        }
    }

    private func applyDisk(_ records: [Item], recovered: [RecoveredNote], workspace: Workspace) throws {
        var next = records
        // Retain the last workspace copy of tasks from the retired Reminders connection.
        // The original reminder stays in its account when the local task is edited.
        if !appleServices.contains(.reminders) {
            for index in next.indices where next[index].kind == .task && next[index].apple != nil {
                next[index].apple = nil
                next[index].sourceName = nil
                next[index].readOnly = false
            }
        }
        var ids = Set(next.map(\.id) + next.compactMap { $0.sharedRevision?.key })
        for task in next where task.kind == .task && task.completed && !task.deleted && task.archivedAt == nil && task.apple == nil && task.remote == nil && task.repeatRule != .none {
            guard let following = nextRepeatingTask(task), ids.insert(following.id).inserted else { continue }
            let saved = try workspace.write(following)
            next.append(saved)
            if !demo, saved.notificationMinutes != nil { Task { try? await MacServices.schedule(saved) } }
        }
        if next != disk {
            if !demo { MacServices.retireAlerts(for: next) }
            disk = next; merge()
        }
        if recovered != recoveredNotes { recoveredNotes = recovered }
        lastRefresh["Workspace"] = .now
    }
    private func nextRepeatingTask(_ item: Item) -> Item? {
        guard let due = item.date else { return nil }
        let unit: Calendar.Component
        switch item.repeatRule {
        case .daily: unit = .day
        case .weekly: unit = .weekOfYear
        case .monthly: unit = .month
        case .yearly: unit = .year
        case .none: return nil
        }
        var calendar = Calendar.current
        if let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        guard let date = calendar.date(byAdding: unit, value: 1, to: due) else { return nil }
        let parent = item.sharedRevision?.key ?? item.id
        let digest = SHA256.hash(data: Data(("repeat:" + parent.uuidString).utf8))
        var next = Item(kind: .task, title: item.title, body: item.body, date: date, allDay: item.allDay,
                        timeZone: item.timeZone, priority: item.priority, estimatedMinutes: item.estimatedMinutes,
                        referenceURLs: item.referenceURLs, notificationMinutes: item.notificationMinutes, repeatRule: item.repeatRule,
                        folder: item.folder, tags: item.tags, subtasks: item.subtasks.map { Subtask(id: $0.id, title: $0.title) })
        next.id = Data(digest.prefix(16)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        return next
    }

    func refresh(focus requestedDay: Date? = nil) {
        reloadDisk()
        guard !demo || fixture else { return }
        for service in appleServices {
            let available = apple.lists(service)
            sources[service] = available
            if defaults.object(forKey:"selected." + service.rawValue) == nil, !available.isEmpty {
                selectedSources[service] = Set(available.map(\.id))
                destinations[service] = apple.preferred(service) ?? available.first(where: \.writable)?.id
                persist(service)
            }
        }
        refreshTask?.cancel()
        busy = true
        let focus = requestedDay ?? day
        refreshTask = Task {
            var next: [Item] = []
            var loadedReminders: Set<String> = []
            for service in appleServices {
                let ids = Set((sources[service] ?? []).map(\.id)).intersection(selectedSources[service] ?? [])
                guard apple.authorized(service), !ids.isEmpty else { continue }
                do {
                    let rows = try await apple.load(events: service == .calendar ? ids : [], reminders: service == .reminders ? ids : [], focus: focus)
                    guard !Task.isCancelled else { return }
                    next += rows
                    if service == .reminders { loadedReminders = ids }
                    if service == .reminders && !unconfirmedReminders.isEmpty {
                        // EventKit can return an older list snapshot just after it commits a reminder.
                        unconfirmedReminders.subtract(rows.compactMap { $0.apple?.identifier })
                        for identifier in unconfirmedReminders {
                            guard let record = apple.reminder(withIdentifier: identifier), let ref = record.apple else {
                                unconfirmedReminders.remove(identifier)
                                continue
                            }
                            if ids.contains(ref.calendarID) { next.append(record) }
                        }
                    }
                    didRefresh(service.rawValue)
                    for id in ids { lastRefresh[id] = .now }
                } catch {
                    guard !Task.isCancelled else { return }
                    integrationErrors[service.rawValue] = error.localizedDescription
                    next += external.filter { ids.contains($0.apple?.calendarID ?? "") }
                }
            }
            guard !Task.isCancelled else { return }
            external = next
            confirmedReminderLists = loadedReminders
            calendarInputsLoaded = true
            merge()
            busy = false
        }
    }
    func didRefresh(_ name: String) {
        lastRefresh[name] = .now
        if Connector(rawValue:name) != nil { defaults.set(lastRefresh[name],forKey:"lastSync." + name) }
        integrationErrors.removeValue(forKey:name)
    }
    func setCaptureList(_ id: String?) {
        captureListID = id
        defaults.set(id, forKey:"inbox.captureList")
        if let id, !selectedSources[.reminders, default: []].contains(id) { toggleSource(id, service:.reminders) }
    }
    func finishRefresh() async {
        repeat { await refreshTask?.value } while busy && !Task.isCancelled
    }
    private func merge() {
        var byID = Dictionary(disk.filter { $0.apple == nil || $0.deleted }.map { ($0.id, $0) }, uniquingKeysWith: { a,_ in a })
        let cached = disk.filter { $0.apple != nil && !$0.deleted }
        let byIdentifier = Dictionary(cached.map { (Self.appleKey($0.apple!, external: false), $0) }, uniquingKeysWith: { a,_ in a })
        let externalGroups = Dictionary(grouping: cached, by: { Self.portableKey($0.apple!) })
        let incomingGroups = Dictionary(grouping: external, by: { Self.portableKey($0.apple!) })
        let byExternal = Dictionary(cached.map { (Self.appleKey($0.apple!, external: true), $0) }, uniquingKeysWith: { a,_ in a })
        for var item in external {
            guard let ref = item.apple else { continue }
            let key = Self.portableKey(ref)
            let portable = externalGroups[key]?.count == 1 && incomingGroups[key]?.count == 1 ? externalGroups[key]?.first : nil
            if let overlay = byIdentifier[Self.appleKey(ref, external: false)] ?? byExternal[Self.appleKey(ref, external: true)] ?? portable {
                item.id = overlay.id
                item.estimatedMinutes = overlay.estimatedMinutes
                item.folder = overlay.folder
                item.collectionID = overlay.collectionID
                item.properties = overlay.properties
                item.tags = overlay.tags
                item.links = overlay.links
                item.starred = overlay.starred
                item.subtasks = overlay.subtasks
                item.attachments = overlay.attachments
                item.workBlockFor = overlay.workBlockFor
                item.reviewedDay = overlay.reviewedDay
                item.plannedDay = overlay.plannedDay
                item.boardPlacement = overlay.boardPlacement
                item.archivedAt = overlay.archivedAt
                item.inboxOverride = overlay.inboxOverride
                item.state = overlay.state
                item.revision = overlay.revision
            }
            byID[item.id] = item
        }
        if let id = focus.log.session?.taskID, let task = byID[id],
           task.completed || task.deleted || task.archivedAt != nil {
            focus.end()
        }
        if let id = topBarTaskID, let item = byID[id], item.kind != .task || item.deleted || item.completed || item.archivedAt != nil {
            setTopBarTask(nil)
        }
        savedViews = byID.values.filter { !$0.deleted }.compactMap(\.savedView).sorted { $0.name < $1.name }
        archivedItems = byID.values.filter { $0.isPlannerItem && !$0.deleted && $0.archivedAt != nil }.sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
        let live = byID.values.filter { !$0.deleted && $0.archivedAt == nil }
        folderNames = Set(live.filter { $0.groupType == "Folder" }.map(\.title) + live.filter(\.isPlannerItem).map(\.folder).filter { !$0.isEmpty }).sorted()
        tagNames = Set(live.filter { $0.groupType == "Tag" }.map(\.title) + live.flatMap(\.tags)).sorted()
        items = byID.values.filter { $0.isPlannerItem && $0.archivedAt == nil }.sorted { a,b in
            if a.date == b.date { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
            return (a.date ?? .distantFuture) < (b.date ?? .distantFuture)
        }
        scheduleCalendarPlanSync()
    }

    func setCalendarPlanSyncEnabled(_ enabled: Bool) {
        calendarPlanSyncEnabled = enabled
        defaults.set(enabled, forKey: "calendar.plan.publish")
        calendarPublicationTask?.cancel()
        if enabled { scheduleCalendarPlanSync() }
        else { calendarPlanSyncStatus = "Paused" }
    }

    private func scheduleCalendarPlanSync() {
        guard calendarPlanSyncEnabled, calendarInputsLoaded, !demo || fixture else { return }
        calendarPublicationTask?.cancel()
        calendarPublicationTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self else { return }
            do { _ = try syncPlannerCalendarNow() }
            catch { calendarPlanSyncStatus = error.localizedDescription }
        }
    }

    func syncPlannerCalendarNow() throws -> CalendarPublicationResult {
        guard calendarPlanSyncEnabled, calendarInputsLoaded, let workspace, !demo || fixture,
              let store = apple as? CalendarPublicationStore else {
            throw PlannerError.message("Enable calendar sync and load your workspace first.")
        }
        guard apple.authorized(.calendar) else {
            throw PlannerError.message("Allow LifeOS full Calendar access in System Settings to sync your planner.")
        }
        let publisher = CalendarPublication(store: store, indexURL: publicationIndex(in: workspace))
        let result = try publisher.reconcile(items: items, confirmedReminderLists: confirmedReminderLists, destination: destinations[.calendar])
        calendarPlanSyncStatus = result.summary
        return result
    }
    func verifyPlannerCalendar() throws -> String {
        guard !demo, let workspace else { throw PlannerError.message("Load your workspace before verifying calendar sync.") }
        return try ApplePlanner().verifyPublication(items: items, indexURL: publicationIndex(in: workspace))
    }

    private func publicationIndex(in workspace: Workspace) -> URL {
        // Workspace moves copy records with their UUIDs. EventKit identifiers belong to the
        // Mac, so keep links in Application Support across workspace moves and iCloud downloads.
        let base = fixture ? workspace.url : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LifeOS Calendar", isDirectory: true)
        return base.appendingPathComponent("publication.json")
    }
    private static func portableKey(_ ref: AppleRef) -> String {
        ref.external + "|" + (ref.occurrence.map { String($0.timeIntervalSinceReferenceDate) } ?? "")
    }
    private static func appleKey(_ ref: AppleRef, external: Bool) -> String {
        let key = external ? ref.calendarID + "|" + ref.external : ref.identifier
        return key + "|" + (ref.occurrence.map { String($0.timeIntervalSinceReferenceDate) } ?? "")
    }
    func connect(_ service: AppleService) async {
        do {
            guard try await apple.request(service) else {
                throw PlannerError.message("Access is off. Enable LifeOS in System Settings → Privacy & Security → \(service == .calendar ? "Calendars" : "Reminders").")
            }
            sources[service] = apple.lists(service)
            if selectedSources[service, default: []].isEmpty {
                let lists = sources[service] ?? []
                selectedSources[service] = Set(lists.map(\.id))
                destinations[service] = apple.preferred(service) ?? lists.first(where: \.writable)?.id
                persist(service)
            }
            refresh()
        } catch { message = error.localizedDescription }
    }
    private func persist(_ service: AppleService) {
        defaults.set(Array(selectedSources[service] ?? []), forKey: "selected." + service.rawValue)
        defaults.set(destinations[service], forKey: "default." + service.rawValue)
    }
    func toggleSource(_ id: String, service: AppleService) {
        if selectedSources[service, default: []].contains(id) { selectedSources[service]?.remove(id) }
        else { selectedSources[service, default: []].insert(id) }
        if destinations[service] == nil || !selectedSources[service, default: []].contains(destinations[service]!) {
            destinations[service] = sources[service]?.first { $0.writable && selectedSources[service, default: []].contains($0.id) }?.id
        }
        if service == .reminders, id == captureListID, !selectedSources[service, default: []].contains(id) { setCaptureList(nil) }
        persist(service); refresh()
    }
    func setDefault(_ id: String, service: AppleService) {
        destinations[service] = id; persist(service)
    }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.message = "Choose or create a dedicated LifeOS folder in iCloud Drive."
        panel.prompt = "Use this folder"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if FileManager.default.fileExists(atPath: cloud.path) { panel.directoryURL = cloud }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try useWorkspace(url) } catch { message = error.localizedDescription }
    }
    func useWorkspace(_ url: URL) throws {
            let destination = try Workspace(url)
            if workspace?.url.standardizedFileURL != url.standardizedFileURL { try workspace?.copyContents(to: destination) }
            defaults.set(try url.bookmarkData(), forKey: "workspace.bookmark")
            scopedURL?.stopAccessingSecurityScopedResource()
            scopedURL = url.startAccessingSecurityScopedResource() ? url : nil
            workspace = destination; workspacePath = url.path; reloadDisk()
    }
    func navigate(_ next: Page) {
        connections = false
        if page == next {
            if next == .today, !Calendar.current.isDateInToday(day) { day = .now }
            return
        }
        backStack.append(page); forwardStack.removeAll(); visit(next)
    }
    private func visit(_ next: Page) {
        railHistory.removeAll()
        rail = next == .upcoming ? .inbox : .queue
        showRail = false
        selection = nil; search = ""; page = next
        if case .saved(let id) = next, let view = savedViews.first(where: { $0.id == id }) { layout = view.layout; search = view.query }
        if next == .today { day = .now }; if next == .upcoming { day = .now; layout = .list; rail = .inbox }; if next == .tasks || next == .inbox { layout = .list }
    }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    func back() { if let p = backStack.popLast() { forwardStack.append(page); visit(p) } }
    func forward() { if let p = forwardStack.popLast() { backStack.append(page); visit(p) } }
    func select(_ id: UUID) { connections = false; openRail(.details); selection = id }
    private var creationPage: Page {
        if case .saved(let id) = page { return savedViews.first { $0.id == id }?.origin ?? .inbox }
        return page
    }
    var taskPlanningDate: Date { creationPage == .today ? day : .now }
    var creationKind: ItemKind {
        switch creationPage {
        case .habits: return .habit
        case .notes: return .note
        case .calendar, .events: return .event
        case .collections: return .collection
        default: return .task
        }
    }
    var creationLabel: String { "New " + creationKind.rawValue }
    func createOnPage() {
        if connections || page == .lists { navigate(.plan) }
        if page == .plan { backlogCapture = true }
        else { new(creationKind) }
    }
    private var pendingCapture: Editor?
    func finishCapture() {
        guard let draft = pendingCapture else { return }
        pendingCapture = nil
        editor = draft
    }
    func prepareCapture(_ kind: ItemKind, input: String) {
        pendingCapture = captureDraft(kind, input: input)
        capture = false
    }
    func captureDraft(_ kind: ItemKind, input: String) -> Editor {
        let parsed = CaptureParser.parse(input)
        var captured = draft(kind, title: parsed.title, date: parsed.date, tags: parsed.tags)
        if [.task, .habit].contains(kind), let date = parsed.date, !parsed.hasTime {
            captured.item.allDay = true
            captured.item.date = Calendar.current.startOfDay(for: date)
        }
        return captured
    }
    func new(_ kind: ItemKind, title: String = "", date: Date? = nil) {
        editor = draft(kind, title: title, date: date, tags: [])
    }
    private func draft(_ kind: ItemKind, title: String, date: Date?, tags: [String]) -> Editor {
        var item = Item(kind: kind, title: title)
        let origin = creationPage
        if kind == .task && origin == .today { item.plannedDay = Item.dayKey(day) }
        item.date = date ?? ([.event,.habit].contains(kind) || origin == .today || origin == .upcoming ? day : nil)
        if kind == .task, page == .tasks, date == nil { item.date = Calendar.current.startOfDay(for: .now) }
        if kind == .event { item.end = item.date?.addingTimeInterval(3600); item.timeZone = TimeZone.current.identifier }
        if kind == .habit {
            item.repeatRule = .daily
            if date == nil {
                item.allDay = true
                item.date = Calendar.current.startOfDay(for: [.today, .upcoming, .calendar].contains(origin) ? day : .now)
            }
        }
        if kind == .task && date == nil && item.date != nil { item.allDay = true }
        item.tags = tags
        switch origin {
        case .plan where kind == .task: item.folder = boardList ?? ""
        case .collection(let id): item.collectionID = id
        case .folder(let name): item.folder = name
        case .tag(let name): if !item.tags.contains(name) { item.tags.append(name) }
        case .favorites: item.starred = true
        case .inbox: item.inboxOverride = true
        default: break
        }
        return Editor(item: item)
    }
    func edit(_ item: Item) { editor = Editor(item: item, original: item) }
    func destination(for kind: ItemKind) -> String? {
        switch kind { case .event: destinations[.calendar]; case .task: page == .inbox ? captureListID ?? destinations[.reminders] : destinations[.reminders]; default: nil }
    }
    @discardableResult func save(_ input: Item, original: Item?, destination: String?, selectSaved: Bool = true, recordHistory: Bool = true) -> Bool {
        do {
            guard let workspace else { throw PlannerError.message("Choose a workspace folder in Connections first.") }
            var item = input
            if item.kind == .task {
                if !item.completed { item.completedAt = nil }
                else if original?.completed == false && item.completedAt == nil { item.completedAt = .now }
            }
            item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !item.title.isEmpty else { throw PlannerError.message("Give this item a title.") }
            guard !item.readOnly else { throw PlannerError.message("This item belongs to a read-only calendar.") }
            if item.kind == .event {
                guard let start = item.date, let end = item.end, end > start else { throw PlannerError.message("Choose an end time after the start time.") }
            }
            if item.remote != nil, destination != nil { throw PlannerError.message("This item belongs to its connected service.") }
            let isNative = item.apple != nil || destination != nil
            if isNative {
                guard let target = destination ?? item.apple?.calendarID else { throw PlannerError.message("Choose a destination.") }
                item = try apple.save(item, previous: original, destination: target)
                if item.kind == .task, original?.apple == nil, let ref = item.apple { unconfirmedReminders.insert(ref.identifier) }
            }
            do { item = try workspace.write(item) }
            catch {
                if isNative {
                    defer { refresh() }
                    if item.workBlockFor != nil {
                        let writeIssue = error
                        do {
                            if let original, let source = original.apple?.calendarID {
                                _ = try apple.save(original, previous: item, destination: source)
                            } else { try apple.remove(item) }
                        } catch {
                            throw PlannerError.message("Open Apple Calendar to check this block before retrying. LifeOS could not save the link or reverse the calendar change. " + error.localizedDescription)
                        }
                        throw writeIssue
                    }
                    editor = nil
                    throw PlannerError.message("The Apple item was saved, but its LifeOS details could not be saved. " + error.localizedDescription)
                }
                throw error
            }
            if isNative {
                external.removeAll { $0.id == item.id || ($0.apple != nil && $0.apple == original?.apple) }
                external.append(item)
            }
            if !demo && (item.notificationMinutes != nil || original?.notificationMinutes != nil) {
                Task { do { try await MacServices.schedule(item) } catch { message = error.localizedDescription } }
            }
            if recordHistory && !undoing { recordChange((original, item, false)) }
            // Publish the record returned by the coordinated write as part of this save.
            if let index = disk.firstIndex(where: { $0.id == item.id }) { disk[index] = item }
            else { disk.append(item) }
            merge()
            if selectSaved { selection = item.id }
            if selectSaved, recordHistory, !undoing, original == nil, item.kind == .task, page == .tasks {
                lastCreatedTaskID = item.id
            }
            if item.kind == .task {
                let event: HookEvent
                if original == nil { event = .created }
                else if original?.completed != item.completed { event = item.completed ? .completed : .reopened }
                else { event = .updated }
                outboundHooks.enqueue(event, item: item, workspace: workspacePath)
            }
            if isNative { refresh() }
            else if item.kind == .task && item.completed && item.repeatRule != .none { reloadDisk() }
            return true
        } catch { message = error.localizedDescription; return false }
    }
    func setPlannedDay(_ day: String?, for id: UUID, recordHistory: Bool = true, placement: BoardPlacement? = nil) -> Bool {
        guard var task = active.first(where: { $0.id == id && $0.kind == .task }), let workspace else {
            message = "This task is no longer available."
            return false
        }
        guard task.plannedDay != day || task.boardPlacement != placement else { return true }
        guard day == nil || !task.completed else { message = "Reopen this task before planning it."; return false }
        do {
            // Planning is a workspace annotation. The source owns the reminder's due date and alerts.
            let original = task
            task.plannedDay = day
            task.boardPlacement = placement
            let saved = try workspace.write(task)
            outboundHooks.enqueue(.updated, item: saved, workspace: workspacePath)
            if recordHistory { recordChange((original, saved, true)) }
            reloadDisk()
            return true
        } catch { message = error.localizedDescription; return false }
    }

    @discardableResult func undoEdit() -> Bool {
        guard !history.isEmpty else { return false }
        let change = history[history.count - 1]
        guard undoChange(at: history.count - 1) else { return false }
        if let baseline = storedRecord(id: change.after.id) { redoStack.append((change, baseline)) }
        return true
    }

    @discardableResult func redoEdit() -> Bool {
        guard let entry = redoStack.last, let current = storedRecord(id: entry.baseline.id) else { return false }
        let change = entry.change
        var baseline = entry.baseline
        baseline.modified = current.modified
        baseline.revision = current.revision
        let compatible = change.planOnly
            ? current.plannedDay == baseline.plannedDay && current.boardPlacement == baseline.boardPlacement
            : current == baseline
        guard compatible else { message = "This task changed after Undo. Open it to review the latest version."; return false }
        undoing = true
        defer { undoing = false }
        let applied: Bool
        if change.planOnly {
            applied = setPlannedDay(change.after.plannedDay, for: current.id, recordHistory: false, placement: change.after.boardPlacement)
        } else if current.deleted != change.after.deleted {
            applied = remove(current)
        } else {
            var next = change.after
            next.revision = current.revision
            next.apple = current.apple
            applied = save(next, original: current, destination: current.apple?.calendarID, selectSaved: false, recordHistory: false)
        }
        guard applied, let after = storedRecord(id: current.id) else { return false }
        redoStack.removeLast()
        history.append((change.before, after, change.planOnly))
        return true
    }

    @discardableResult func undoBooking(_ block: Item) -> Bool {
        guard let index = history.lastIndex(where: { $0.after.id == block.id }),
              history[index].after == block else {
            message = "This booking has since changed. Open the block to review it."
            return false
        }
        return undoChange(at: index)
    }

    private func undoChange(at index: Int) -> Bool {
        let change = history[index]
        guard let current = items.first(where: { $0.id == change.after.id }) else {
            message = "This item is no longer available in this workspace."
            return false
        }
        if change.planOnly {
            guard current.plannedDay == change.after.plannedDay, current.boardPlacement == change.after.boardPlacement else {
                message = "This task’s plan changed since that edit."
                return false
            }
            guard setPlannedDay(change.before?.plannedDay, for: current.id, recordHistory: false, placement: change.before?.boardPlacement) else { return false }
            history.remove(at: index)
            return true
        }
        if change.after.workBlockFor != nil && (current.date != change.after.date || current.end != change.after.end || current.deleted != change.after.deleted) {
            message = "This work block has changed. Open it to see its current time."
            return false
        }
        if current.apple == nil {
            var expected = change.after
            expected.modified = current.modified
            expected.revision = current.revision
            guard expected == current else {
                message = "This item changed since that edit. Open its details to review the latest version."
                return false
            }
        }
        undoing = true
        defer { undoing = false }
        let succeeded: Bool
        if change.before == nil || change.before?.deleted != change.after.deleted {
            succeeded = remove(current)
        } else if var before = change.before {
            before.revision = current.revision
            before.apple = current.apple
            succeeded = save(before, original: current, destination: current.apple?.calendarID)
        } else { return false }
        if succeeded {
            history.remove(at: index)
            if bookingReceipt?.id == change.after.id {
                bookingReceipt = history.last(where: { $0.after.id == change.after.id && $0.after.workBlockFor != nil })?.after
            }
        }
        return succeeded
    }
    func toggle(_ item: Item, on occurrence: Date? = nil, selectSaved: Bool = true) {
        guard let current = items.first(where: { $0.id == item.id }), !current.readOnly, !current.deleted else { return }
        let date = occurrence ?? day
        let desired = !item.isDone(on: date)
        guard current.isDone(on: date) != desired else { return }
        var next = current
        if current.kind == .habit {
            let key = Item.dayKey(date)
            if desired { next.habitDays.append(key) } else { next.habitDays.removeAll { $0 == key } }
        } else { next.completed = desired }
        if save(next, original: current, destination: current.apple?.calendarID, selectSaved: selectSaved), next.completed, focus.log.session?.taskID == next.id { focus.end() }
    }
    func archive(_ item: Item, restore: Bool = false) {
        guard let workspace, var current = (restore ? archivedItems : active).first(where: { $0.id == item.id }) else { return }
        do {
            current.archivedAt = restore ? nil : .now
            _ = try workspace.write(current)
            outboundHooks.enqueue(.updated, item: current, workspace: workspacePath)
            if !demo, current.apple == nil, current.notificationMinutes != nil {
                Task { do { try await MacServices.schedule(current) } catch { message = error.localizedDescription } }
            }
            if !restore, focus.log.session?.taskID == current.id { focus.end() }
            if selection == current.id { closeDetails() }
            reloadDisk()
        } catch { message = error.localizedDescription }
    }

    @discardableResult func remove(_ item: Item) -> Bool {
        do {
            guard let workspace, !item.readOnly else { return false }
            if item.apple != nil && !item.deleted { try apple.remove(item) }
            var next = item; next.deleted.toggle()
            if !next.deleted, let ref = next.apple {
                next.apple = nil
                guard save(next, original: nil, destination: ref.calendarID, selectSaved: false, recordHistory: false) else { return false }
                selection = nil
                if !undoing { recordChange((item, next, false)) }
                return true
            }
            _ = try workspace.write(next); selection = nil
            outboundHooks.enqueue(next.deleted ? .deleted : .created, item: next, workspace: workspacePath)
            if !undoing { recordChange((item, next, false)) }
            if !demo && item.notificationMinutes != nil { Task { try? await MacServices.schedule(next) } }
            external.removeAll { $0.id == item.id || ($0.apple != nil && $0.apple == item.apple) }
            refresh()
            return true
        } catch { message = error.localizedDescription; return false }
    }
    func reschedule(_ item: Item, to date: Date, preserveHour: Bool = false) {
        if item.kind == .task { findTime(for: item, on: date); return }
        var next = item; var start = date
        if preserveHour, let old = item.date {
            let cal = Calendar.current
            start = cal.date(bySettingHour: cal.component(.hour, from: old), minute: cal.component(.minute, from: old), second: 0, of: date) ?? date
        }
        next.date = start
        if item.kind == .event { next.end = start.addingTimeInterval(item.end?.timeIntervalSince(item.date ?? start) ?? 3600) }
        _ = save(next, original: item, destination: item.apple?.calendarID)
    }
    var active: [Item] { items.filter { !$0.deleted } }
    var visible: [Item] {
        let cal = Calendar.current
        var source = page
        if case .saved(let id) = source { source = savedViews.first { $0.id == id }?.origin ?? .inbox }
        let result = items.filter { item in
            if source == .trash { return item.deleted }
            guard !item.deleted else { return false }
            switch source {
            case .lists: return false
            case .collections: return item.kind == .collection
            case .collection(let id): return item.collectionID == id
            case .today: return item.isOnAgenda(on: day)
            case .upcoming: return item.date.map { $0 >= cal.startOfDay(for: day) && $0 < cal.date(byAdding: .day, value: 30, to: day)! } ?? false
            case .tasks: return item.kind == .task
            case .events: return item.kind == .event
            case .notes: return item.kind == .note
            case .habits: return item.kind == .habit
            case .inbox: return isInInbox(item)
            case .favorites: return item.starred
            case .folder(let name): return item.folder == name
            case .tag(let name): return item.tags.contains(name)
            default: return true
            }
        }
        return result.filter { matches($0, search) }
    }
    func matches(_ item: Item, _ query: String) -> Bool {
        query.isEmpty || ([item.title,item.body,item.folder,item.kind.label,item.state.rawValue] + item.tags).joined(separator: " ").localizedCaseInsensitiveContains(query)
    }
    func createGroup(_ value: String, type: String) {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, ["Folder","Tag"].contains(type) else { return }
        do {
            if !(type == "Folder" ? folderNames : tagNames).contains(name) {
                try workspace?.write(Item(kind:.note,title:name,groupType:type)); reloadDisk()
            }
            navigate(type == "Folder" ? .folder(name) : .tag(name))
        } catch { message = error.localizedDescription }
    }
    func saveView(name: String) {
        var origin = page
        if case .saved(let id) = page { origin = savedViews.first { $0.id == id }?.origin ?? .inbox }
        let view = SavedView(name: name, query: search, layout: layout, origin: origin)
        do { try workspace?.write(Item(id: view.id, kind: .note, title: name, savedView: view)); reloadDisk(); navigate(.saved(view.id)) }
        catch { message = error.localizedDescription }
    }
}
