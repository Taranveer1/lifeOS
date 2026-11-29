import Foundation
import AppKit

@main enum Entry {
    @MainActor static func main() async {
        if CommandLine.arguments.contains("--use-icloud") {
            let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            do {
                guard FileManager.default.fileExists(atPath:root.path) else { throw PlannerError.message("Sign in to iCloud Drive on this Mac first.") }
                let planner = Planner()
                let target = root.appendingPathComponent("LifeOS",isDirectory:true)
                try planner.useWorkspace(target)
                print("LifeOS workspace: " + planner.workspacePath)
            } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
        } else if CommandLine.arguments.contains("--sync-planner-calendar") {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            do {
                let planner = Planner()
                if !planner.apple.authorized(.calendar) {
                    print("Waiting for Calendar access from macOS…"); fflush(stdout)
                    guard try await planner.apple.request(.calendar) else { throw PlannerError.message("LifeOS needs full Calendar access to sync.") }
                }
                planner.refresh()
                await planner.finishRefresh()
                planner.setCalendarPlanSyncEnabled(true)
                print(try planner.syncPlannerCalendarNow().summary)
                print(try planner.verifyPlannerCalendar())
            } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
        } else if CommandLine.arguments.contains("--check-claude-models") {
            do {
                guard let credential = try ClaudeCredential.current(allowInteraction: false) else { throw PlannerError.message("No LifeOS Claude API key was found.") }
                let models = try await ClaudeCatalog.shared.models(key: credential.key)
                print("Available Claude models: \(models.count)")
            } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
        } else if CommandLine.arguments.contains("--check-apple") {
            let apple = ApplePlanner()
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            do {
                for service in AppleService.allCases where !apple.authorized(service) {
                    print("Waiting for macOS access to " + service.rawValue); fflush(stdout)
                    guard try await apple.request(service) else { throw PlannerError.message(service.rawValue + " permission was declined.") }
                }
                try await apple.verifyRoundTrips()
                print("Passed Calendar and Reminders account round trips; temporary lists removed.")
            } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
        } else if CommandLine.arguments.contains("--mcp") {
            let demo = CommandLine.arguments.contains("--demo")
            let folder = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("LifeOS-MCP-\(UUID())") : nil
            await PlannerMCP(planner:Planner(demo:demo,directory:folder)).run()
        } else { LifeOSApp.main() }
    }
}
@MainActor struct PlannerMCP {
    typealias Object = [String:Any]
    let planner: Planner
    private func spec(_ name: String, _ info: String, fields: [String:String] = [:], required: [String] = []) -> Object {
        let properties = fields.map { field, description in
            (field, ["type": field == "completed" ? "boolean" : "string", "description": description])
        }
        return ["name":name,"description":info,"inputSchema":["type":"object","properties":Dictionary(uniqueKeysWithValues: properties),"required":required,"additionalProperties":false] as Object]
    }
    var tools: [Object] {
        [
            spec("search_items","Find active planner items by title, note text, or tag.",fields:["query":"Search text"]),
            spec("get_day","Get events, tasks, and habits for a date.",fields:["date":"YYYY-MM-DD or ISO 8601 timestamp, default today"]),
            spec("get_item","Read one item and its links.",fields:["id":"Item UUID"],required:["id"]),
            spec("create_item","Create a task, event, habit, or note. Tasks and events use the configured Apple destination.",fields:["kind":"task, event, habit, or note","title":"Item title","body":"Note or description","date":"ISO 8601 start or due time","end":"ISO 8601 event end"],required:["kind","title"]),
            spec("update_item","Edit the supplied fields of an item.",fields:["id":"Item UUID","title":"New title","body":"New notes","date":"ISO 8601 date","end":"ISO 8601 event end","state":"Open, In progress, Waiting"],required:["id"]),
            spec("complete_task","Set task completion or record a habit check-in.",fields:["id":"Item UUID","completed":"true or false"],required:["id","completed"]),
            spec("link_items","Link two planner items.",fields:["id":"Item UUID","target":"Related UUID"],required:["id","target"]),
            spec("undo_edit","Undo the last edit in this MCP session.")
        ]
    }
    func run() async {
        while let line = readLine() {
            guard let request = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? Object else { send(["jsonrpc":"2.0","id":NSNull(),"error":["code":-32700,"message":"Parse error"]]); continue }
            if let response = await handle(request) { send(response) }
        }
    }
    private func send(_ response: Object) {
        guard var data = try? JSONSerialization.data(withJSONObject:response) else { return }
        data.append(10); FileHandle.standardOutput.write(data)
    }
    func handle(_ request: Object) async -> Object? {
        guard let id = request["id"] else { return nil }
        let params = request["params"] as? Object ?? [:]
        let result: Object
        switch request["method"] as? String {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let version = ["2024-11-05","2025-03-26","2025-06-18","2025-11-25"].contains(requested) ? requested : "2025-11-25"
            result = ["protocolVersion":version,"capabilities":["tools":[:] as Object],"serverInfo":["name":"LifeOS","version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.5.1"]]
        case "ping": result = [:]
        case "tools/list": result = ["tools":tools]
        case "tools/call":
            do {
                planner.refresh(); await planner.finishRefresh()
                guard let name = params["name"] as? String else { throw PlannerError.message("Missing tool name.") }
                let raw = params["arguments"] as? Object ?? [:]
                var arguments: [String: String] = [:]
                for (field, value) in raw {
                    if let string = value as? String { arguments[field] = string }
                    else if field == "completed", let bool = value as? NSNumber, CFGetTypeID(bool) == CFBooleanGetTypeID() { arguments[field] = bool.boolValue ? "true" : "false" }
                    else { throw PlannerError.message("Invalid value for " + field + ".") }
                }
                let value = try call(name, arguments)
                result = ["content":[["type":"text","text":value]]]
            } catch { result = ["isError":true,"content":[["type":"text","text":error.localizedDescription]]] }
        default: return ["jsonrpc":"2.0","id":id,"error":["code":-32601,"message":"Method not found"]]
        }
        return ["jsonrpc":"2.0","id":id,"result":result]
    }
    private func call(_ name: String,_ args:[String:String]) throws -> String {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        func encode(_ items:[Item]) throws -> String { String(decoding:try encoder.encode(items),as:UTF8.self) }
        func date(_ field:String) throws -> Date? {
            guard let value = args[field] else { return nil }
            if name == "get_day", let day = FoodDate.parse(value) { return day }
            let format = ISO8601DateFormatter()
            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = format.date(from: value) ?? ISO8601DateFormatter().date(from:value) else { throw PlannerError.message("Invalid ISO 8601 \(field).") }
            return date
        }
        if name == "search_items" { return try encode(Array(planner.active.filter { planner.matches($0,args["query"] ?? "") }.prefix(200))) }
        if name == "get_day" { let d = try date("date") ?? Date(); return try encode(planner.active.filter { $0.isOnAgenda(on:d) }) }
        if name == "undo_edit" {
            guard planner.canUndoEdit else { throw PlannerError.message("There are no session edits to undo.") }
            guard planner.undoEdit() else { throw PlannerError.message(planner.message ?? "Undo failed.") }
            return "Edit undone."
        }
        let original = planner.active.first { $0.id.uuidString.caseInsensitiveCompare(args["id"] ?? "") == .orderedSame }
        var item: Item
        if name == "create_item" {
            guard let kind = ItemKind(rawValue:args["kind"] ?? ""), let title = args["title"] else { throw PlannerError.message("A valid kind and title are required.") }
            item = Item(kind:kind,title:title)
            if kind == .habit { item.date = Calendar.current.startOfDay(for: .now); item.repeatRule = .daily; item.allDay = args["date"] == nil }
        } else {
            guard let original else { throw PlannerError.message("Unknown item ID.") }; item = original
        }
        switch name {
        case "get_item": return try encode([item])
        case "create_item","update_item":
            if let title = args["title"] { item.title = title }
            if let body = args["body"] { item.body = body }
            if let start = try date("date") {
                if let end = item.end, let old = item.date { item.end = start.addingTimeInterval(end.timeIntervalSince(old)) }
                item.date = start
            }
            if let end = try date("end") { item.end = end }
            if item.kind == .event && item.end == nil { item.end = item.date?.addingTimeInterval(3600) }
            if let name = args["state"] {
                guard let state = TaskState(rawValue: name), item.kind == .task else { throw PlannerError.message("Choose a valid task state.") }
                item.state = state
            }
        case "complete_task":
            guard [.task,.habit].contains(item.kind), let value = args["completed"].flatMap(Bool.init) else { throw PlannerError.message("Provide true or false for a task or habit.") }
            if item.kind == .habit { let key = Item.dayKey(.now); item.habitDays.removeAll { $0 == key }; if value { item.habitDays.append(key) } }
            else { item.completed = value }
        case "link_items":
            guard let target = args["target"].flatMap(UUID.init(uuidString:)), target != item.id, planner.active.contains(where: { $0.id == target }) else { throw PlannerError.message("Unknown target ID.") }
            if !item.links.contains(target) { item.links.append(target) }
        default: throw PlannerError.message("Unknown tool.")
        }
        let destination = original?.apple?.calendarID ?? (original == nil ? planner.destination(for:item.kind) : nil)
        guard planner.save(item,original:original,destination:destination) else { throw PlannerError.message(planner.message ?? "Save failed.") }
        return try encode([planner.items.first(where: { $0.id == item.id }) ?? item])
    }
}
