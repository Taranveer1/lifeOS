import Foundation
import CryptoKit

struct RecoveredNote: Identifiable, Equatable {
    let url: URL
    let item: Item
    var id: URL { url }
}

enum WorkspaceError: LocalizedError {
    case conflict, invalidFile(String)
    var errorDescription: String? {
        switch self {
        case .conflict: "This item changed in another window or on another Mac. Your edit was saved in Recovered Edits in the workspace folder. Reopen the item to see the latest version."
        case .invalidFile(let name): "LifeOS could not read \(name). The original file is still in the workspace."
        }
    }
}

/// Each item is coordinated independently. Tombstones travel through iCloud Drive like edits.
struct Workspace {
    let url: URL
    private var records: URL { url.appendingPathComponent("Items", isDirectory: true) }
    var assets: URL { url.appendingPathComponent("Attachments", isDirectory: true) }

    init(_ url: URL) throws {
        self.url = url
        for dir in [records, assets] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
    private func available(_ dir: URL, requireDownloaded: Bool = false) throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey])
        return try files.filter { file in
            if file.pathExtension == "icloud" || (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus) == .notDownloaded {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                if requireDownloaded { throw PlannerError.message("Wait for iCloud to download the workspace items, then try again.") }
                return false
            }
            return file.pathExtension == "json"
        }
    }
    func read(requireDownloaded: Bool = false) throws -> [Item] {
        try available(records, requireDownloaded: requireDownloaded).map { file in
            var result: Result<Item, Error>?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { target in
                result = Result { try JSONDecoder().decode(Item.self, from: Data(contentsOf: target)) }
            }
            if let error { throw error }
            guard let item = try? result?.get() else { throw WorkspaceError.invalidFile(file.lastPathComponent) }
            if (try file.resourceValues(forKeys:[.ubiquitousItemHasUnresolvedConflictsKey])).ubiquitousItemHasUnresolvedConflicts == true {
                // Archive a readable copy even if this Mac never edits the conflicted note.
                for version in NSFileVersion.unresolvedConflictVersionsOfItem(at:file) ?? [] {
                    try recover(Data(contentsOf:version.url), id:item.id)
                }
            }
            return item
        }
    }

    func recoveredNotes() throws -> [RecoveredNote] {
        let folder = url.appendingPathComponent("Recovered Edits")
        guard FileManager.default.fileExists(atPath:folder.path) else { return [] }
        return try available(folder).compactMap { file in
            let item = try JSONDecoder().decode(Item.self, from:Data(contentsOf:file))
            guard item.kind == .note, item.savedView == nil, item.groupType == nil || item.groupType == "Project next step" else { return nil }
            return RecoveredNote(url:file, item:item)
        }.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    @discardableResult func write(_ item: Item) throws -> Item {
        let target = records.appendingPathComponent(item.id.uuidString + ".json")
        var result: Result<Item, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forMerging, error: &error) { file in
            result = Result {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if FileManager.default.fileExists(atPath: file.path) {
                    let disk = try JSONDecoder().decode(Item.self, from: Data(contentsOf: file))
                    if disk == item { return disk }
                    if disk.revision != item.revision {
                        try recover(encoder.encode(item), id: item.id)
                        throw WorkspaceError.conflict
                    }
                }
                for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? [] {
                    try recover(Data(contentsOf: version.url), id: item.id)
                    version.isResolved = true
                }
                var copy = item
                copy.modified = Date()
                copy.revision += 1
                try encoder.encode(copy).write(to: file, options: .atomic)
                return copy
            }
        }
        if let error { throw error }
        return try result!.get()
    }
    private func recover(_ data: Data, id: UUID) throws {
        let folder = url.appendingPathComponent("Recovered Edits")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digest = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        let file = folder.appendingPathComponent("\(id)-\(digest).json")
        if !FileManager.default.fileExists(atPath:file.path) { try data.write(to:file, options:.atomic) }
    }
    func copyContents(to destination: Workspace) throws {
        for item in try read() {
            for attachment in item.attachments {
                let target = destination.assets.appendingPathComponent(attachment.filename)
                if !FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.copyItem(at: assets.appendingPathComponent(attachment.filename), to: target)
                }
            }
            let target = destination.records.appendingPathComponent(item.id.uuidString + ".json")
            // Existing destination records are authoritative when reopening a synced workspace.
            if !FileManager.default.fileExists(atPath: target.path) { try destination.write(item) }
            else {
                let other = try JSONDecoder().decode(Item.self,from:Data(contentsOf:target))
                var comparable = item; comparable.modified = other.modified; comparable.revision = other.revision
                if comparable != other { try destination.recover(JSONEncoder().encode(item),id:item.id) }
            }
        }
    }
}

private struct WorkspaceArchive: Codable {
    let items: [Item]
    let files: [String: Data]
    var sessions: [RecordedSession]?
    var priority: [UUID]?
    var recovered: [Item]?
}

struct ArchiveMetadata {
    let sessions: [RecordedSession]
    let priority: [UUID]
}

extension Workspace {
    func exportArchive(to destination: URL, sessions: [RecordedSession] = [], priority: [UUID] = []) throws {
        let items = try read(requireDownloaded: true)
        var files: [String: Data] = [:]
        let dir = url.appendingPathComponent("Recovered Edits")
        var edits: [Item] = []
        if FileManager.default.fileExists(atPath: dir.path) {
            edits = try available(dir, requireDownloaded: true).map {
                try JSONDecoder().decode(Item.self, from: Data(contentsOf: $0))
            }
        }
        for name in Set((items + edits).flatMap(\.attachments).map(\.filename)) {
            files[name] = try Data(contentsOf: assets.appendingPathComponent(name))
        }
        let bytes = try JSONEncoder().encode(WorkspaceArchive(items: items, files: files, sessions: sessions, priority: priority, recovered: edits))
        try bytes.write(to: destination, options: .atomic)
    }

    @discardableResult func importArchive(from source: URL, confirm: ((String) throws -> Void)? = nil) throws -> ArchiveMetadata {
        let archive = try JSONDecoder().decode(WorkspaceArchive.self, from: Data(contentsOf: source))
        guard (archive.sessions ?? []).allSatisfy({ $0.seconds.isFinite && $0.seconds >= 0 && $0.ended >= $0.started }) else {
            throw PlannerError.message("Invalid focus history in backup.")
        }
        let existing = Dictionary(try read(requireDownloaded: true).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        var needed: [String: Data] = [:]
        var newItems: [Item] = []
        // Validate the entire archive before making any changes to the destination.
        for item in archive.items {
            guard seen.insert(item.id).inserted else { throw PlannerError.message("This backup contains a duplicate item.") }
            let local = existing[item.id]
            if local == nil { newItems.append(item) }
            for attachment in item.attachments {
                let name = attachment.filename
                guard let bytes = archive.files[name] else { throw PlannerError.message("The backup is missing an attachment: " + attachment.name) }
                let target = assets.appendingPathComponent(name)
                if let local {
                    // A retry can repair a missing asset without reintroducing a removed attachment.
                    guard local.attachments.contains(where: { $0.filename == name }),
                          !FileManager.default.fileExists(atPath: target.path) else { continue }
                }
                if FileManager.default.fileExists(atPath: target.path), try Data(contentsOf: target) != bytes {
                    throw PlannerError.message("A different copy of " + attachment.name + " already exists in this workspace.")
                }
                needed[name] = bytes
            }
        }
        for attachment in (archive.recovered ?? []).flatMap(\.attachments) {
            let name = attachment.filename
            guard let bytes = archive.files[name] else {
                throw PlannerError.message("A recovered edit is missing its attachment: " + attachment.name)
            }
            let target = assets.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path), try Data(contentsOf: target) != bytes {
                throw PlannerError.message("A recovered attachment differs from the local copy: " + attachment.name)
            }
            needed[name] = bytes
        }
        try confirm?("""
            Add \(newItems.count) missing records and check \(needed.count) attachments. \
            Merge \(archive.sessions?.count ?? 0) focus sessions and \(archive.recovered?.count ?? 0) recovered edits. \
            Existing records stay in place. Reminders sync will pause for review.
            """)
        // Install assets first, so even an interrupted restore has no new records with dangling references.
        for (name, bytes) in needed {
            try installArchiveFile(bytes, at: assets.appendingPathComponent(name), verifyExisting: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for item in newItems {
            try installArchiveFile(encoder.encode(item), at: records.appendingPathComponent(item.id.uuidString + ".json"), verifyExisting: false)
        }
        for edit in archive.recovered ?? [] {
            try recover(encoder.encode(edit), id: edit.id)
        }
        return ArchiveMetadata(sessions: archive.sessions ?? [], priority: archive.priority ?? [])
    }

    private func installArchiveFile(_ bytes: Data, at url: URL, verifyExisting: Bool) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { target in
            result = Result {
                if FileManager.default.fileExists(atPath: target.path) {
                    if verifyExisting, try Data(contentsOf: target) != bytes {
                        throw PlannerError.message("The attachment changed during restore: " + target.lastPathComponent)
                    }
                    return
                }
                try bytes.write(to: target, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw WorkspaceError.invalidFile(url.lastPathComponent) }
        try result.get()
    }
}
