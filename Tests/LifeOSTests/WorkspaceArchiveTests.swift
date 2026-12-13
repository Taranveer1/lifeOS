import XCTest
@testable import LifeOS

final class WorkspaceArchiveTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    @MainActor func testRestoreRelaunchAndRetryPreserveRecordsViewsAndAttachmentData() throws {
        let root = try temporaryDirectory()
        let source = try Workspace(root.appendingPathComponent("Source"))
        let destination = try Workspace(root.appendingPathComponent("Restore"))
        let file = Attachment(name: "diagram.bin")
        let bytes = Data([0, 255, 19, 10])
        try bytes.write(to: source.assets.appendingPathComponent(file.filename))
        let task = try source.write(Item(kind: .task, title: "Review"))
        let note = try source.write(Item(kind: .note, title: "Design review", body: "Original", links: [task.id], attachments: [file]))
        let view = SavedView(name: "Review notes", query: "Design", layout: .table, origin: .notes)
        try source.write(Item(id: view.id, kind: .note, title: view.name, savedView: view))
        let url = root.appendingPathComponent("Export.lifeosbackup")
        try source.exportArchive(to: url)
        try destination.importArchive(from: url)

        let planner = Planner(demo: true, directory: destination.url, examples: false)
        XCTAssertEqual(planner.savedViews, [view])
        planner.navigate(.saved(view.id))
        XCTAssertEqual(planner.visible, [note])
        XCTAssertEqual(planner.layout, .table)
        let restoredFile = destination.assets.appendingPathComponent(file.filename)
        XCTAssertEqual(try Data(contentsOf: restoredFile), bytes)

        var newer = note
        newer.body = "Local changes after restore"
        let saved = try destination.write(newer)
        try FileManager.default.removeItem(at: restoredFile)
        try destination.importArchive(from: url)
        try destination.importArchive(from: url)
        XCTAssertEqual(try destination.read().count, 3)
        XCTAssertEqual(try destination.read().first { $0.id == note.id }, saved)
        XCTAssertEqual(try Data(contentsOf: restoredFile), bytes)
    }

    func testIncompleteArchiveAndAssetCollisionMakeNoPartialRecords() throws {
        let root = try temporaryDirectory()
        let source = try Workspace(root.appendingPathComponent("Source"))
        let destination = try Workspace(root.appendingPathComponent("Restore"))
        let file = Attachment(name: "diagram.bin")
        let bytes = Data([0, 255, 19, 10])
        try bytes.write(to: source.assets.appendingPathComponent(file.filename))
        try source.write(Item(kind: .note, title: "First"))
        try source.write(Item(kind: .note, title: "Diagram", attachments: [file]))
        let url = root.appendingPathComponent("Export.lifeosbackup")
        try source.exportArchive(to: url)
        let original = try Data(contentsOf: url)
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        archive["files"] = [String: String]()
        try JSONSerialization.data(withJSONObject: archive).write(to: url)
        XCTAssertThrowsError(try destination.importArchive(from: url))
        XCTAssertTrue(try destination.read().isEmpty)
        try original.write(to: url)
        let target = destination.assets.appendingPathComponent(file.filename)
        let localData = Data([99])
        try localData.write(to: target)
        XCTAssertThrowsError(try destination.importArchive(from: url))
        XCTAssertTrue(try destination.read().isEmpty)
        XCTAssertEqual(try Data(contentsOf: target), localData)
    }
}

extension WorkspaceArchiveTests {
    @MainActor func testBackupRestoresFocusOnceAndIncludesConflictingTasks() throws {
        let root = try temporaryDirectory()
        let source = try Workspace(root.appendingPathComponent("source"))
        let attachment = Attachment(name: "original.txt")
        let bytes = Data("original".utf8)
        try bytes.write(to: source.assets.appendingPathComponent(attachment.filename))
        let task = try source.write(Item(kind: .task, title: "Work", attachments: [attachment]))
        var next = task
        next.attachments = []
        next.title = "Newer"
        try source.write(next)
        XCTAssertThrowsError(try source.write(task))
        let session = RecordedSession(taskID: task.id, title: task.title, phase: .focus, started: .now.addingTimeInterval(-60), ended: .now, seconds: 60)
        let url = root.appendingPathComponent("backup")
        try source.exportArchive(to: url, sessions: [session], priority: [task.id])
        let dest = try Workspace(root.appendingPathComponent("target"))
        XCTAssertThrowsError(try dest.importArchive(from: url) { _ in throw CancellationError() })
        XCTAssertTrue(try dest.read().isEmpty)
        let restored = dest.assets.appendingPathComponent(attachment.filename)
        XCTAssertFalse(FileManager.default.fileExists(atPath: restored.path))
        let planner = Planner(demo: true, directory: dest.url, examples: false)
        for _ in 0..<2 { planner.restoreMetadata(try dest.importArchive(from: url)) }
        XCTAssertEqual(try Data(contentsOf: restored), bytes)
        XCTAssertEqual(planner.focus.log.sessions?.count, 1)
        XCTAssertEqual(planner.focus.log.seconds[task.id], 60)
        XCTAssertEqual(planner.boardPriority, [task.id])
        let copies = try FileManager.default.contentsOfDirectory(atPath: dest.url.appendingPathComponent("Recovered Edits").path)
        XCTAssertEqual(copies.count, 1)
    }
}
