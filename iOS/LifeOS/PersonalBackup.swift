import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import CommonCrypto

/// Only the local journal and phone-owned task files travel in this archive.
/// Credentials, HealthKit samples and external workspace bookmarks stay on device.
struct PersonalBackup: Codable {
    let version: Int
    let date: Date
    let journal: JournalData
    let tasks: [String: Data]

    enum Failure: LocalizedError {
        case invalid, password, unreadable
        var errorDescription: String? {
            switch self {
            case .invalid: "The backup is incomplete or uses an unsupported format."
            case .password: "Check the passphrase and backup file. No records were changed."
            case .unreadable: "Recover the unreadable journal before exporting."
            }
        }
    }

    @MainActor static func capture(journal: Journal, board: PhoneTasks) throws -> Self {
        guard journal.readable, !board.busy else { throw Failure.unreadable }
        let dir = board.local.appendingPathComponent("Items")
        var files: [String: Data] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        where url.pathExtension == "json" {
            files[url.lastPathComponent] = try Data(contentsOf: url)
        }
        let payload = Self(version: 1, date: .now, journal: journal.data, tasks: files)
        try payload.validate()
        return payload
    }

    func validate() throws {
        guard version == 1, Set(journal.entries.map(\.id)).count == journal.entries.count,
              Set(journal.weights.map(\.id)).count == journal.weights.count,
              Set((journal.blocks ?? []).map(\.id)).count == (journal.blocks ?? []).count
        else { throw Failure.invalid }
        for (name, bytes) in tasks {
            guard let record = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let key = record["id"] as? String, let id = UUID(uuidString: key),
                  name == id.uuidString + ".json", record["kind"] as? String == "task",
                  record["title"] is String, record["revision"] is Int,
                  record["remote"] == nil, record["apple"] == nil, record["sharedRevision"] == nil
            else { throw Failure.invalid }
        }
    }

    // Never replace a newer task or resurrect an existing tombstone.
    func installMissingTasks(in root: URL, commitJournal: () throws -> Void) throws {
        try validate()
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let staged = stage.appendingPathComponent("Items")
        try fm.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        for (name, bytes) in tasks {
            try bytes.write(to: staged.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        }
        _ = try WorkspaceTaskFile.snapshot(stage)
        let dir = root.appendingPathComponent("Items")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var added: [URL] = []
        do {
            for name in tasks.keys {
                let url = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { continue }
                try fm.moveItem(at: staged.appendingPathComponent(name), to: url)
                added.append(url)
            }
            try commitJournal()
        } catch {
            for url in added { try? fm.removeItem(at: url) }
            throw error
        }
    }

    private static func key(_ password: String, salt: [UInt8]) throws -> SymmetricKey {
        var result = [UInt8](repeating: 0, count: 32)
        let code = password.withCString { text in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, password.utf8.count,
                                  salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                  600_000, &result, 32)
        }
        guard code == kCCSuccess else { throw Failure.password }
        return SymmetricKey(data: result)
    }

    private static let magic = Data("LifeOS1".utf8)

    func encrypted(password: String) throws -> Data {
        guard password.count >= 10 else { throw Failure.password }
        let salt = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
        let secret = try Self.key(password, salt: salt)
        let box = try AES.GCM.seal(JSONEncoder().encode(self), using: secret, authenticating: Self.magic)
        guard let combined = box.combined else { throw Failure.invalid }
        return Self.magic + Data(salt) + combined
    }

    static func open(_ bytes: Data, password: String) throws -> Self {
        guard bytes.starts(with: magic), bytes.count > magic.count + 16 else { throw Failure.invalid }
        let body = bytes.dropFirst(magic.count)
        let secret = try key(password, salt: Array(body.prefix(16)))
        let clear: Data
        do {
            let box = try AES.GCM.SealedBox(combined: body.dropFirst(16))
            clear = try AES.GCM.open(box, using: secret, authenticating: magic)
        } catch { throw Failure.password }
        let backup = try JSONDecoder().decode(Self.self, from: clear)
        try backup.validate()
        return backup
    }
}

private struct EncryptedDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw PersonalBackup.Failure.invalid }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct BackupSettings: View {
    @EnvironmentObject private var journal: Journal
    @EnvironmentObject private var board: PhoneTasks
    @State private var password = ""
    @State private var working = false
    @State private var exporting = false
    @State private var importing = false
    @State private var document: EncryptedDocument?
    @State private var preview: PersonalBackup?
    @State private var message = ""
    @AppStorage("backup.lastExport") private var lastExport: Double = 0

    var body: some View {
        Form {
            Section("Encrypted backup") {
                Text("Includes your journal, food library, training, focus history and local tasks. Linked folders, sign-ins and Apple Health data stay separate.")
                SecureField("Passphrase · 10+ characters", text: $password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Keep the passphrase somewhere safe. LifeOS cannot recover it.").font(.footnote)
                Button("Save encrypted copy to Files") { export() }
                    .disabled(password.count < 10 || !journal.readable || board.busy)
                Button("Open backup from Files") { importing = true }.disabled(password.count < 10)
                if lastExport > 0 {
                    LabeledContent("Last export", value: Date(timeIntervalSince1970: lastExport).formatted())
                }
            }
            Section("Local journal recovery") {
                Text("LifeOS keeps earlier journals on this device. These copies exclude task files.").font(.footnote)
                ForEach(journal.snapshots, id: \.self) { url in
                    let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    Button((url.pathExtension == "before-restore" ? "Before restore" : "Journal") + " · " + (date?.formatted() ?? "Preview")) {
                        do {
                            let data = try JSONDecoder().decode(JournalData.self, from: Data(contentsOf: url))
                            preview = PersonalBackup(version: 1, date: date ?? .now, journal: data, tasks: [:])
                        } catch { message = error.localizedDescription }
                    }
                }
            }
            if working { ProgressView("Preparing backup…") }
            if !message.isEmpty { Text(message) }
        }
        .disabled(working)
        .navigationTitle("Backup and restore")
        .fileExporter(isPresented: $exporting, document: document, contentType: .data, defaultFilename: "LifeOS.lifeosbackup") { result in
            do { _ = try result.get(); lastExport = Date.now.timeIntervalSince1970; message = "Encrypted backup saved." }
            catch { message = error.localizedDescription }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do { load(try result.get()) } catch { message = error.localizedDescription }
        }
        .alert("Replace this iPhone’s journal?", isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }), presenting: preview) { backup in
            Button("Restore", role: .destructive) {
                Task {
                    do {
                        try await board.restore(backup, journal: journal)
                        message = "Journal restored. Review your tasks before resuming Reminders sync."
                    } catch { message = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("\(backup.date.formatted()) · \(backup.journal.entries.count) food entries, \(backup.journal.weights.count) weigh-ins, \(backup.journal.blocks?.count ?? 0) blocks, \(backup.tasks.count) task files. Only missing local tasks will be added. The current journal will be saved and Reminders sync paused.")
        }
    }

    private func export() {
        let passphrase = password
        working = true
        Task {
            defer { working = false }
            do {
                let archive = try PersonalBackup.capture(journal: journal, board: board)
                let bytes = try await Task.detached { try archive.encrypted(password: passphrase) }.value
                document = EncryptedDocument(bytes)
                exporting = true
            } catch { message = error.localizedDescription }
        }
    }

    private func load(_ url: URL) {
        let passphrase = password
        working = true
        Task {
            defer { working = false }
            do {
                preview = try await Task.detached {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try PersonalBackup.open(Data(contentsOf: url), password: passphrase)
                }.value
            } catch { message = error.localizedDescription }
        }
    }
}
