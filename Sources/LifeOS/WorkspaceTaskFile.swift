import Foundation

/// A projection of a workspace item. Mutations patch the current document so desktop-only fields survive.
struct WorkspaceTask: Identifiable {
    let id: URL
    let title: String
    let folder: String
    let created: Date
    let date: Date?
    let plannedDay: String?
    let placement: BoardPlacement?
    let completed: Bool
    let completedAt: Date?
    let writable: Bool
    let revision: Int
    var allDay: Bool = false

    func lane(on day: Date) -> PlanningLane {
        PlanningLane.lane(plannedDay: plannedDay, date: date, placement: placement, on: day)
    }
}

enum WorkspaceTaskEdit { case complete(Bool), move(PlanningLane), details(String,Date?,Bool), delete }
enum TaskFileError: LocalizedError {
    case invalidFolder, downloading, changed, readOnly, invalidRecord, emptyTitle
    var errorDescription: String? {
        switch self {
        case .invalidFolder: "Choose the LifeOS workspace folder that contains Items."
        case .downloading: "iCloud is downloading your workspace. Pull to refresh when the files are available."
        case .changed: "This task changed on another device. Refresh and try again."
        case .readOnly: "This task is managed by its original app."
        case .invalidRecord: "A workspace record could not be read. Your files are intact."
        case .emptyTitle: "Enter a task title."
        }
    }
}

enum WorkspaceTaskFile {
    static func object(at file: URL) throws -> [String: Any] {
        guard let data = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else { throw TaskFileError.invalidRecord }
        return data
    }
    static func write(_ document: [String: Any], to file: URL) throws {
        try JSONSerialization.data(withJSONObject: document, options: .sortedKeys).write(to: file, options: .atomic)
    }
    struct Snapshot {
        var rows: [WorkspaceTask]
        var notice: String?
    }
    static func read(_ root: URL) throws -> [WorkspaceTask] { try snapshot(root).rows }
    static func snapshot(_ root: URL) throws -> Snapshot {
        let items = root.appendingPathComponent("Items", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: items.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw TaskFileError.invalidFolder }
        let files = try FileManager.default.contentsOfDirectory(at: items, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey])
        var downloading = false
        var tasks: [WorkspaceTask] = []
        for file in files {
            if file.pathExtension == "icloud" || (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus) == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                downloading = true
                continue
            }
            guard file.pathExtension == "json" else { continue }
            var error: NSError?
            var result: Result<[String: Any], Error>?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { url in result = Result { try object(at: url) } }
            if let error { throw error }
            guard let record = try result?.get() else { throw TaskFileError.invalidRecord }
            guard record["kind"] as? String == "task", record["deleted"] as? Bool != true, record["archivedAt"] == nil,
                  record["groupType"] == nil, record["savedView"] == nil else { continue }
            guard let title = record["title"] as? String, let revision = record["revision"] as? Int,
                  let key = record["id"] as? String, let uuid = UUID(uuidString: key),
                  uuid == UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { throw TaskFileError.invalidRecord }
            var placement: BoardPlacement?
            if let value = record["boardPlacement"] {
                placement = try JSONDecoder().decode(BoardPlacement.self, from: JSONSerialization.data(withJSONObject: value))
            }
            func date(_ key: String) -> Date? { (record[key] as? Double).map(Date.init(timeIntervalSinceReferenceDate:)) }
            tasks.append(WorkspaceTask(id: file, title: title, folder: record["folder"] as? String ?? "",
                                       created: date("created") ?? .distantPast, date: date("date"), plannedDay: record["plannedDay"] as? String,
                                       placement: placement, completed: record["completed"] as? Bool ?? false, completedAt: date("completedAt"),
                                       writable: record["readOnly"] as? Bool != true && record["apple"] == nil && record["remote"] == nil,
                                       revision: revision, allDay:record["allDay"] as? Bool == true))
        }
        return Snapshot(rows: tasks, notice: downloading ? TaskFileError.downloading.localizedDescription : nil)
    }

    static func coordinatedObject(_ file: URL) throws -> [String:Any] {
        var error: NSError?, result: Result<[String:Any],Error>?
        NSFileCoordinator().coordinate(readingItemAt:file, options:[], error:&error) { url in result = Result { try object(at:url) } }
        if let error { throw error }
        guard let result else { throw TaskFileError.invalidRecord }
        return try result.get()
    }
    static func blank(id uuid: UUID, title: String, stamp: Double) -> [String:Any] {
        return ["id": uuid.uuidString, "kind": "task", "title": title, "body": "", "allDay": false,
            "completed": false, "priority": 0, "repeatRule": "none", "state": "Open", "folder": "", "tags": [], "starred": false,
            "subtasks": [], "links": [], "attachments": [], "habitDays": [], "readOnly": false, "created": stamp, "modified": stamp,
            "deleted": false, "revision": 1]
    }
    static func create(title: String, lane: PlanningLane, root: URL, now: Date = .now) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw TaskFileError.emptyTitle }
        let uuid = UUID()
        let stamp = now.timeIntervalSinceReferenceDate
        var record = blank(id:uuid,title:title,stamp:stamp)
        place(&record, in: lane, on: now)
        let file = root.appendingPathComponent("Items").appendingPathComponent(uuid.uuidString + ".json")
        try coordinate(file) { try write(record, to: $0) }
    }

    static func edit(_ task: WorkspaceTask, _ edit: WorkspaceTaskEdit, now: Date = .now) throws {
        guard task.writable else { throw TaskFileError.readOnly }
        try coordinate(task.id) { file in
            var record = try object(at: file)
            guard record["revision"] as? Int == task.revision, record["deleted"] as? Bool != true, record["archivedAt"] == nil,
                  (try file.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey])).ubiquitousItemHasUnresolvedConflicts != true else { throw TaskFileError.changed }
            switch edit {
            case .complete(let value):
                record["completed"] = value
                record["completedAt"] = value ? now.timeIntervalSinceReferenceDate : nil
            case .details(let name,let date,let allDay):
                let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !title.isEmpty else { throw TaskFileError.emptyTitle }
                record["title"] = title
                record["date"] = date?.timeIntervalSinceReferenceDate
                record["allDay"] = allDay
            case .delete: record["deleted"] = true
            case .move(let lane): place(&record, in: lane, on: now)
            }
            record["revision"] = task.revision + 1
            record["modified"] = now.timeIntervalSinceReferenceDate
            try write(record, to: file)
        }
    }
    private static func place(_ record: inout [String: Any], in lane: PlanningLane, on day: Date) {
        record["plannedDay"] = lane == .today ? PlanningLane.dayKey(day) : nil
        switch lane {
        case .today: record.removeValue(forKey: "boardPlacement")
        case .backlog: record["boardPlacement"] = ["backlog": [String: String]()]
        case .week: record["boardPlacement"] = ["week": ["_0": PlanningLane.dayKey(PlanningLane.weekStart(day))]]
        }
    }
    static func coordinate(_ file: URL, _ block: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordinationError) { url in result = Result { try block(url) } }
        if let coordinationError { throw coordinationError }
        guard let result else { throw TaskFileError.invalidRecord }
        try result.get()
    }
}
