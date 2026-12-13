import XCTest
@testable import LifeOS

final class SharedListTests: XCTestCase {
    @MainActor func testIndependentWorkspacesOfflineEditsAndWebhookDelivery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = try Workspace(directory.appendingPathComponent("a"))
        let second = try Workspace(directory.appendingPathComponent("b"))
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        server.arguments = [root.appendingPathComponent("Server/lifeos.py").path]
        let admin = UUID().uuidString
        server.environment = ProcessInfo.processInfo.environment.merging(["PORT": "0", "LIFEOS_DB": directory.appendingPathComponent("server.sqlite").path, "LIFEOS_CREATE_KEY": admin]) { _, test in test }
        let output = Pipe()
        server.standardOutput = output; server.standardError = FileHandle.nullDevice
        try server.run()
        defer { if server.isRunning { server.terminate() }; server.waitUntilExit(); try? FileManager.default.removeItem(at: directory) }
        let ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let address = try ListService.address(String(try XCTUnwrap(ready.split(separator: " ").last)))
        let endpoint = address.appendingPathComponent("lists")
        let created = try await ListService.call(endpoint, key: admin, method: "POST", body: ["name": "Project"])
        let owner = try XCTUnwrap(created["owner"] as? String), editor = try XCTUnwrap(created["editor"] as? String)
        let list = SharedList(url: endpoint.appendingPathComponent(try XCTUnwrap(created["id"] as? String)), name: "Project", owner: true)
        let task = try first.write(Item(kind: .task, title: "Outline", folder: "Project"))
        _ = try first.write(Item(kind: .task, title: "Private", folder: "Other"))
        func sync(_ workspace: Workspace, _ key: String) async throws { try await ListService.sync(list, workspace: workspace, credential: key) }
        try await sync(first, owner); try await sync(second, editor)
        var editorTask = try XCTUnwrap(second.read().first)
        XCTAssertEqual(try second.read().count, 1)
        editorTask.title = "Offline edit"; _ = try second.write(editorTask)
        var ownerTask = try XCTUnwrap(first.read().first { $0.id == task.id })
        ownerTask.title = "Owner edit"; _ = try first.write(ownerTask)
        try await sync(first, owner); try await sync(second, editor); try await sync(second, editor); try await sync(first, owner)
        XCTAssertEqual(Set(try first.read().filter { $0.folder == "Project" }.map(\.title)), ["Owner edit", "Offline edit (conflicting edit)"])
        let hooks = list.url.appendingPathComponent("webhook")
        let enabled = try await ListService.call(hooks, key: owner, method: "POST", body: ["enabled": true])
        let hookURL = address.appendingPathComponent("hooks").appendingPathComponent(list.url.lastPathComponent)
        let headers = ["x-blitzit-secret": try XCTUnwrap(enabled["secret"] as? String), "Idempotency-Key": "test"]
        for _ in 0..<2 { _ = try await NetworkJSON.request(hookURL, method: "POST", headers: headers, body: ["action": "create", "id": "ext-1", "title": "From webhook", "estimate": 15, "description": "Details", "due_date": "2026-12-10"]) }
        try await sync(second, editor)
        let imported = try second.read().filter { $0.title == "From webhook" }
        XCTAssertEqual(imported.count, 1); XCTAssertEqual(imported.first?.estimatedMinutes, 15)
        XCTAssertEqual(imported.first?.body, "Details")
        XCTAssertEqual(imported.first?.date.map { Item.dayKey($0) }, "2026-12-10")
        let accountFields = ["email": "member@example.test", "password": UUID().uuidString]
        let registration = try await ListService.call(address.appendingPathComponent("accounts"), key: admin, method: "POST", body: accountFields)
        let firstToken = try XCTUnwrap(registration["token"] as? String)
        _ = try await ListService.call(list.url.appendingPathComponent("join"), key: firstToken, method: "POST", body: ["invitation": editor])
        let sessions = address.appendingPathComponent("sessions")
        let signedIn = try await ListService.call(sessions, key: "", method: "POST", body: accountFields)
        let nextToken = try XCTUnwrap(signedIn["token"] as? String)
        let memberships = try await ListService.call(address.appendingPathComponent("memberships"), key: nextToken)
        XCTAssertEqual((memberships["lists"] as? [[String:Any]])?.first?["name"] as? String, "Project")
        let enrollment = address.appendingPathComponent("private-lists")
        let enrolled = try await ListService.call(enrollment, key: firstToken, method: "POST", body: ["folder": ""])
        let same = try await ListService.call(enrollment, key: nextToken, method: "POST", body: ["folder": ""])
        XCTAssertEqual(enrolled["id"] as? String, same["id"] as? String)
        let history = address.appendingPathComponent("history")
        let recorded = RecordedSession(taskID: nil, title: "Outline", phase: .focus, started: .now.addingTimeInterval(-60), ended: .now, seconds: 60)
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode([recorded]))
        for _ in 0..<2 { _ = try await ListService.call(history, key: firstToken, method: "POST", body: ["sessions": payload]) }
        let exchange = try await ListService.call(history, key: nextToken)
        let received = try ListService.decoded(exchange["sessions"] ?? [], as: [RecordedSession].self)
        XCTAssertEqual(received.map(\.id), [recorded.id])
        let otherMac = try Workspace(directory.appendingPathComponent("c"))
        try await sync(otherMac, nextToken)
        XCTAssertEqual(try otherMac.read().count, 3)
        _ = try await ListService.call(sessions, key: firstToken, method: "DELETE")
        do { try await sync(otherMac, firstToken); XCTFail("Signed out device retained access") }
        catch { XCTAssertTrue(error.localizedDescription.contains("403")) }
        _ = try await ListService.call(list.url.appendingPathComponent("members"), key: owner, method: "DELETE", body: ["email": accountFields["email"]!])
        do { try await sync(otherMac, nextToken); XCTFail("Removed member retained access") }
        catch { XCTAssertTrue(error.localizedDescription.contains("403")) }
        _ = try await ListService.call(hooks, key: owner, method: "POST", body: ["enabled": false])
        do { _ = try await NetworkJSON.request(hookURL, method: "POST", headers: headers, body: ["title": "Disabled"]); XCTFail("Disabled webhook accepted a task") }
        catch { XCTAssertTrue(error.localizedDescription.contains("403")) }
        _ = try await ListService.call(list.url.appendingPathComponent("invitation"), key: owner, method: "POST", body: [:])
        do { try await sync(second, editor); XCTFail("Revoked invitation retained access") }
        catch { XCTAssertTrue(error.localizedDescription.contains("403")) }
    }
}
