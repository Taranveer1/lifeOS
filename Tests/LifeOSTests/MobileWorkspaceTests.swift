import XCTest
@testable import LifeOS

final class MobileWorkspaceTests: XCTestCase {
    func testPhoneAndMacShareRecordsAndDetectStaleWrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let workspace = try Workspace(dir)
        let native = try workspace.write(Item(kind: .task, title: "From Mac", body: "Keep notes", folder: "Work", tags: ["retain"]))
        try WorkspaceTaskFile.create(title: "From iPhone", lane: .today, root: dir)
        let records = try workspace.read()
        let mobile = try XCTUnwrap(records.first { $0.title == "From iPhone" })
        XCTAssertEqual(PlanningLane.lane(for: mobile, on: .now), .today)
        var rows = try WorkspaceTaskFile.read(dir)
        let source = try XCTUnwrap(rows.first { $0.title == native.title })
        try WorkspaceTaskFile.edit(source, .move(.week))
        XCTAssertThrowsError(try WorkspaceTaskFile.edit(source, .complete(true)))
        rows = try WorkspaceTaskFile.read(dir)
        let refreshed = try XCTUnwrap(rows.first { $0.id == source.id })
        XCTAssertEqual(refreshed.lane(on: .now), .week)
        try WorkspaceTaskFile.edit(refreshed, .complete(true))
        let readBack = try XCTUnwrap(workspace.read().first { $0.id == native.id })
        XCTAssertTrue(readBack.completed)
        XCTAssertNotNil(readBack.completedAt)
        XCTAssertEqual(readBack.revision, native.revision + 2)
        XCTAssertEqual(readBack.tags, ["retain"])
        XCTAssertEqual(readBack.body, "Keep notes")
        XCTAssertEqual(readBack.folder, "Work")
    }
}
