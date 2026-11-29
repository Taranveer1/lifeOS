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
