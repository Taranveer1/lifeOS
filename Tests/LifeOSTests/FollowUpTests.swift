import AppKit
import XCTest
@testable import LifeOS

final class FollowUpTests: XCTestCase {
    let source = ReviewSource(id: "n", title: "Meeting", text: "Remember to book a room\n- [ ] Call Mia\n- [x] Send slides")

    func testRequiresEvidenceFromNamedSource() throws {
        let response = #"[{"source":0,"quote":"book a room","task":"Reserve the meeting room"},{"source":0,"quote":"buy a ticket","task":"Buy ticket"},{"source":3,"quote":"Call Mia","task":"Call Mia"}]"#
        let items = try FollowUpFinder.suggestions(response, sources: [source])
        XCTAssertEqual(items.map(\.title), ["Reserve the meeting room"])
        XCTAssertEqual(items.first?.source.id, "n")
        XCTAssertEqual(FollowUpFinder.explicitReminders([source]).map(\.title), ["book a room", "Call Mia"])
    }

    func testLongNotesPreserveLastFollowUp() {
        let long = ReviewSource(id: "n", title: "Meeting", text: String(repeating: "context ", count: 1500) + "\nRemember to book a room")
        let batches = FollowUpFinder.batches([long, source])
        XCTAssertGreaterThan(batches.count, 1)
        XCTAssertTrue(batches.flatMap { $0 }.allSatisfy { $0.text.count <= 1800 })
        XCTAssertTrue(batches.joined().contains { $0.text.contains("Remember to book a room") })
    }

    func testCheckedItemsAcrossNotes() {
        let done = ReviewSource(id: "other", title: "Friday", text: "- [x] Call Mia")
        XCTAssertEqual(FollowUpFinder.completedChecklists([done, source]), ["call mia", "send slides"])
    }

    @MainActor func testCachedReminderBecomesEditableLocalTask() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Workspace(folder)
        let ref = AppleRef(identifier: "old", external: "id", calendarID: "reminders")
        let previous = try store.write(Item(kind: .task, title: "Call Mia", apple: ref))
        let planner = Planner(demo: true, directory: folder, examples: false)
        var task = try XCTUnwrap(planner.active.first { $0.id == previous.id })
        XCTAssertNil(task.apple)
        XCTAssertEqual(try store.read().first?.apple, ref)
        task.title = "Call Mia after work"
        XCTAssertTrue(planner.save(task, original: planner.active.first, destination: nil))
        XCTAssertEqual(try store.read().first?.title, task.title)
        XCTAssertNil(try store.read().first?.apple)
    }

    @MainActor func testScreenshotProducesReadableEvidenceAndAttachment() throws {
        let image = NSImage(size: NSSize(width: 620, height: 100), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("Remember to book a room" as NSString).draw(at: NSPoint(x: 25, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        let input = try XCTUnwrap(image.tiffRepresentation)
        let source = try FollowUpFinder.imageSource(input, name: "meeting.tiff")
        XCTAssertTrue(source.text.localizedCaseInsensitiveContains("book a room"))
        XCTAssertNotNil(source.imageJPEG)
        let suggestion = try XCTUnwrap(FollowUpFinder.explicitReminders([source]).first)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let planner = Planner(demo: true, directory: folder, examples: false)
        try planner.addFollowUpToBacklog(suggestion)
        let task = try XCTUnwrap(try Workspace(folder).read().first)
        XCTAssertEqual(task.boardPlacement, .backlog)
        XCTAssertTrue(task.body.contains(source.title))
        let attachment = try XCTUnwrap(task.attachments.first)
        let file = try XCTUnwrap(planner.workspace?.assets.appendingPathComponent(attachment.filename))
        XCTAssertEqual(try Data(contentsOf: file), source.imageJPEG)
    }
}
