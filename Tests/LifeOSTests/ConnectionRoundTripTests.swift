import AppKit
import Carbon
import XCTest
@testable import LifeOS

private final class PlannerConnectorFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        let host = url.host ?? ""
        let path = url.path
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        let expected = host == "api.trello.com" ? "OAuth oauth_consumer_key=\"test\", oauth_token=\"test\"" :
            ["api.linear.app", "api.clickup.com"].contains(host) ? "test" : "Bearer test"
        XCTAssertEqual(authorization, expected)
        var payload: Any = [String: Any]()
        switch (host, method, path) {
        case ("graph.microsoft.com", "GET", "/v1.0/me/todo/lists/work/tasks"):
            payload = ["value": [["id": "a", "title": "Graph task", "status": "notStarted"]]]
        case ("graph.microsoft.com", "PATCH", "/v1.0/me/todo/lists/work/tasks/a"):
            XCTAssertEqual(Self.body(of: request)["status"] as? String, "completed")
        case ("graph.microsoft.com", "GET", "/v1.0/me/calendars/work/calendarView"):
            payload = ["value": [["id": "b", "subject": "Trip", "isAllDay": true,
                                  "start": ["dateTime": "2026-11-30T00:00:00", "timeZone": "UTC"],
                                  "end": ["dateTime": "2026-12-01T00:00:00", "timeZone": "UTC"]]]]
        case ("graph.microsoft.com", "PATCH", "/v1.0/me/calendars/work/events/b"):
            XCTAssertEqual(Self.body(of: request)["subject"] as? String, "Trip updated")
        case ("api.trello.com", "GET", "/1/boards/abc/cards/open"):
            payload = [["id": "card", "name": "Draft", "dueComplete": false]]
        case ("api.trello.com", "PUT", "/1/cards/card"):
            XCTAssertEqual(Self.body(of: request)["dueComplete"] as? Bool, true)
        case ("tasks.googleapis.com", "GET", "/tasks/v1/lists/@default/tasks"):
            payload = ["items": [["id": "abc", "title": "Google task", "status": "needsAction"]]]
        case ("tasks.googleapis.com", "PATCH", "/tasks/v1/lists/@default/tasks/abc"):
            XCTAssertEqual(Self.body(of: request)["status"] as? String, "completed")
        case ("api.github.com", "GET", "/repos/demo/planner/issues"):
            payload = [["id": 51, "number": 3, "title": "Issue", "state": "open"],
                       ["id": 52, "number": 4, "title": "Excluded PR", "pull_request": [:]]]
        case ("api.github.com", "PATCH", "/repos/demo/planner/issues/3"):
            XCTAssertEqual(Self.body(of: request)["state"] as? String, "closed")
        case ("app.asana.com", "GET", "/api/1.0/projects/42/tasks"):
            payload = ["data": [["gid": "abc", "name": "Asana task", "completed": false]]]
        case ("app.asana.com", "PUT", "/api/1.0/tasks/abc"):
            XCTAssertEqual((Self.body(of: request)["data"] as? [String: Bool])?["completed"], true)
        case ("api.clickup.com", "GET", "/api/v2/list/42/task"):
            payload = ["tasks": [["name": "ClickUp task", "id": "abc", "status": ["type": "open"]]]]
        case ("api.clickup.com", "GET", "/api/v2/list/42"):
            payload = ["statuses": [["type": "closed", "status": "Shipped"]]]
        case ("api.clickup.com", "PUT", "/api/v2/task/abc"):
            XCTAssertEqual(Self.body(of: request)["status"] as? String, "Shipped")
        case ("www.googleapis.com", "GET", "/calendar/v3/users/me/calendarList"):
            payload = ["items": [["id": "calendar", "primary": true, "accessRole": "writer"]]]
        case ("www.googleapis.com", "GET", "/calendar/v3/calendars/calendar/events"):
            payload = ["items": [["id": "event", "summary": "Trip", "start": ["date": "2026-11-27"], "end": ["date": "2026-11-28"]]]]
        case ("www.googleapis.com", "PATCH", "/calendar/v3/calendars/calendar/events/event"):
            payload = ["id": "event"]
        case ("api.todoist.com", "GET", "/api/v1/tasks"):
            payload = ["results": [["id": "task", "content": "Buy milk", "due": ["date":"2026-11-27"]]]]
        case ("api.todoist.com", "POST", "/api/v1/tasks/task"):
            XCTAssertEqual(Self.body(of: request)["due_date"] as? String, "2026-11-30")
        case ("api.todoist.com", "POST", "/api/v1/tasks/task/close"): break
        case ("api.ticktick.com", "GET", "/open/v1/project/project/data"):
            payload = ["tasks": [["id": "task", "title": "Training"]]]
        case ("api.ticktick.com", "POST", "/open/v1/task/task"): break
        case ("api.linear.app", "POST", "/graphql"):
            let body = Self.body(of: request)
            if (body["query"] as? String)?.hasPrefix("mutation") == true {
                payload = ["data": ["issueUpdate": ["success": true]]]
            } else {
                let entry: [String: Any] = ["id": "issue", "title": "Ship", "state": ["type": "started"], "team": ["states": ["nodes": [["id": "done", "type": "completed"]]]]]
                payload = ["data": ["viewer": ["assignedIssues": ["nodes": [entry], "pageInfo": ["hasNextPage": false]]]]]
            }
        case ("api.notion.com", "POST", "/v1/data_sources/source/query"):
            let properties: [String: Any] = ["Name": ["type": "title", "title": [["plain_text": "Review"]]], "Done": ["type": "checkbox", "checkbox": false]]
            payload = ["results": [["id": "page", "properties": properties]]]
        case ("api.notion.com", "PATCH", "/v1/pages/page"): break
        default: XCTFail("Unexpected connector request \(method) \(host)\(path)")
        }
        if method == "PATCH" || (method == "POST" && (path == "/open/v1/task/task" || path.hasSuffix("/close"))) {
            let body = Self.body(of: request)
            if host == "www.googleapis.com" { XCTAssertEqual(body["summary"] as? String, "Trip updated") }
            if host == "api.ticktick.com" { XCTAssertEqual(body["status"] as? Int, 2) }
            if host == "api.notion.com" {
                let fields = body["properties"] as? [String: [String: Any]]
                XCTAssertEqual(fields?["Done"]?["checkbox"] as? Bool, true)
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}

final class ConnectionRoundTripTests: XCTestCase {
    @MainActor func testCloudConnectorImportsAndWriteBacksWithHTTPFixtures() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlannerConnectorFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = ConnectorClient(session: session, credential: { _ in "test" }, googleHeaders: { ["Authorization": "Bearer test"] }, googleTaskHeaders: { ["Authorization": "Bearer test"] }, microsoftHeaders: { _ in ["Authorization": "Bearer test"] })
        for (service, scope) in [(Connector.google, "primary"), (.todoist, ""), (.linear, ""), (.ticktick, "project"), (.notion, "source"), (.github, "demo/planner"), (.asana, "42"), (.clickup, "42"), (.googleTasks, "@default"), (.trello, "abc"), (.msTasks, "work"), (.msCalendar, "work")] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let planner = Planner(demo: true, directory: folder, examples: false)
            planner.defaults.set(true, forKey: "connection.write." + service.rawValue)
            let count = try await ConnectorSync.synchronize(service, scope: scope, planner: planner, client: client)
            XCTAssertEqual(count, 1, service.rawValue)
            let original = try XCTUnwrap(planner.active.first)
            var edited = original
            if service == .google || service == .msCalendar { XCTAssertTrue(edited.allDay); edited.title += " updated" }
            else { edited.completed = true }
            if service == .todoist {
                XCTAssertTrue(edited.allDay)
                edited.date = FoodDate.parse("2026-11-30")
            }
            XCTAssertTrue(planner.save(edited, original: original, destination: nil))
            _ = try await ConnectorSync.synchronize(service, scope: scope, planner: planner, client: client)
            let saved = try XCTUnwrap(planner.active.first)
            XCTAssertEqual(planner.active.count, 1, service.rawValue)
            XCTAssertEqual(saved.remote?.snapshot, RemoteFields(edited), service.rawValue)
        }
    }

    func testImportPreservesScheduleAndRejectsInvalidEvents() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("schedule.csv")
        let start = try XCTUnwrap(FoodDate.parse("2026-11-26"))
        let habit = Item(kind: .habit, title: "Run", date: start, allDay: true, repeatRule: .weekly)
        let event = Item(kind: .event, title: "Trip", date: start, end: start.addingTimeInterval(86400), allDay: true, timeZone: "America/New_York")
        try Transfer.csv([event, habit]).write(to: file, atomically: true, encoding: .utf8)
        var rows = try Transfer.load(file)
        let mapping = Dictionary(uniqueKeysWithValues: rows[0].enumerated().map { ($0.element, $0.offset) })
        var bad = rows[1]
        bad[mapping["End"]!] = "2026-11-01"
        rows.append(bad)
        let records = Transfer.records(rows: rows, mapping: mapping, source: file.lastPathComponent)
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].timeZone, event.timeZone)
        XCTAssertTrue(records[0].allDay)
        XCTAssertEqual(records[1].repeatRule, .weekly)
        XCTAssertTrue(records[1].allDay)

        let pdf = folder.appendingPathComponent("Minutes.pdf")
        let document = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: document))
        var bounds = CGRect(x: 0, y: 0, width: 200, height: 120)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        let text = NSAttributedString(string: "Review plan", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        context.textPosition = CGPoint(x: 10, y: 50)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
        context.closePDF()
        try (document as Data).write(to: pdf)
        let pdfRows = try Transfer.load(pdf)
        XCTAssertTrue(pdfRows[1][2].contains("Review plan"))
    }
}

extension ConnectionRoundTripTests {
    @MainActor func testAppleNotesImportAndPlainNoteWriteBackUsingAppleEventFixtures() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let planner = Planner(demo: true, directory: root, examples: false)
        planner.defaults.set(true, forKey: "connection.write.Apple Notes")
        let folder = "LifeOS Fixture"
        let html = "<div>Agenda</div><div>First draft</div>"
        var writes = 0
        let client = ConnectorClient(notesScript: { source, args in
            let values = NSAppleEventDescriptor.list()
            if args.count == 1 {
                XCTAssertEqual(args, [folder])
                XCTAssertTrue(source.contains("password protected"))
                for (id, name, body, markup, attachments) in [
                    ("fixture-1", "Agenda", "First draft", html, 0),
                    ("fixture-2", "Rich", "Attachment", "<div><img></div>", 1)
                ] {
                    let row = NSAppleEventDescriptor.list()
                    for (i, field) in [id, name, name + "\n" + body, markup].enumerated() {
                        row.insert(NSAppleEventDescriptor(string: field), at: i + 1)
                    }
                    row.insert(NSAppleEventDescriptor(int32: Int32(attachments)), at: 5)
                    values.insert(row, at: values.numberOfItems + 1)
                }
            } else {
                XCTAssertTrue(source.contains("expected"))
                XCTAssertEqual(args, ["fixture-1", html, "<div>Agenda</div><div>Done &amp; ready</div>"])
                writes += 1
            }
            return values
        })
        _ = try await ConnectorSync.synchronize(.notes, scope: folder, planner: planner, client: client)
        let original = try XCTUnwrap(planner.active.first(where: { $0.title == "Agenda" }))
        XCTAssertEqual(original.body, "First draft")
        XCTAssertTrue(try XCTUnwrap(planner.active.first(where: { $0.title == "Rich" })).readOnly)
        var local = original
        local.body = "Done & ready"
        XCTAssertTrue(planner.save(local, original: original, destination: nil))
        _ = try await ConnectorSync.synchronize(.notes, scope: folder, planner: planner, client: client)
        XCTAssertEqual(writes, 1)
    }
}

extension ConnectionRoundTripTests {
    func testSpreadsheetAndTextImportsFromFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let parts = root.appendingPathComponent("xl/worksheets")
        try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for ext in ["md", "txt"] {
            let file = root.appendingPathComponent("Brief." + ext)
            try "Meeting notes".write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(try Transfer.load(file).last, ["Brief", "note", "Meeting notes"])
        }
        let tsv = root.appendingPathComponent("tasks.tsv")
        try "\u{feff}Title\tNotes\r\nCall\t\"Two\nlines\"".write(to: tsv, atomically: true, encoding: .utf8)
        XCTAssertEqual(try Transfer.load(tsv), [["Title", "Notes"], ["Call", "Two\nlines"]])
        let sheet = """
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>
        <row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="inlineStr"><is><t>Notes</t></is></c></row>
        <row r="2"><c r="A2" t="inlineStr"><is><t>Shopping</t></is></c><c r="C2" t="inlineStr"><is><t>Oats</t></is></c></row>
        </sheetData></worksheet>
        """
        try sheet.write(to: parts.appendingPathComponent("sheet1.xml"), atomically: true, encoding: .utf8)
        try "<sst><si><t>Title</t></si></sst>".write(to: root.appendingPathComponent("xl/sharedStrings.xml"), atomically: true, encoding: .utf8)
        let process = Process()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-qr", "shopping.xlsx", "xl"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(try Transfer.load(root.appendingPathComponent("shopping.xlsx")), [["Title", "", "Notes"], ["Shopping", "", "Oats"]])
    }
}
