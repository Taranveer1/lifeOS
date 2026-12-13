import AppKit
import Carbon
import SwiftUI

struct RemoteFields: Codable, Equatable {
    var title: String
    var body: String
    var complete: Bool
    var date: Date?
    var end: Date?
    var allDay: Bool?
    var zone: String?
    init(_ item: Item) {
        title = item.title; body = item.body; complete = item.completed; date = item.date; end = item.end; allDay = item.allDay; zone = item.timeZone
    }
    func apply(to item: inout Item) {
        item.title = title; item.body = body; item.completed = complete; item.date = date; item.end = end; item.allDay = allDay ?? false; item.timeZone = zone
    }
}
struct RemoteLink: Codable, Equatable {
    var service: String
    var key: String
    var snapshot: RemoteFields
}
struct ExternalEntry {
    var key: String
    var item: Item
    var aux = ""
}
enum Connector: String, CaseIterable { case msTasks = "Microsoft To Do", msCalendar = "Microsoft Calendar", trello = "Trello", googleTasks = "Google Tasks", github = "GitHub Issues", asana = "Asana", clickup = "ClickUp", google = "Google Calendar", obsidian = "Obsidian", notes = "Apple Notes", todoist = "Todoist", linear = "Linear", notion = "Notion", ticktick = "TickTick" }

struct IntegrationSettings: View {
    @EnvironmentObject var planner: Planner
    @State private var connection = Connector.obsidian
    let showPicker: Bool
    init(initial: Connector = .obsidian, showPicker: Bool = true) {
        _connection = State(initialValue: initial)
        self.showPicker = showPicker
    }
    @State private var key = ""
    @State private var trelloKey = ""
    @State private var location = ""
    @State private var status = ""
    @AppStorage("ms.calendar.weeks") private var weeks = 2
    @AppStorage("ms.calendar.accepted") private var acceptedOnly = false
    @AppStorage("ms.tasks.completed") private var includeCompleted = true
    @AppStorage("ms.tasks.completionSync") private var completionSync = true
    @AppStorage("ms.calendar.deleteSync") private var deleteCalendar = false
    @AppStorage("ms.tasks.deleteSync") private var unlinkTasks = false
    @State private var working = false
    @State private var writeBack = false
    @State private var autoSync = false
    @State private var feed = ""
    @State private var client = UserDefaults.standard.string(forKey:"google.client") ?? ""
    @State private var calendars: [[String:Any]] = []
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if showPicker { Picker("Connection",selection:$connection) { ForEach(Connector.allCases,id:\.self) { Text($0.rawValue).tag($0) } }.disabled(working) }
            switch connection {
            case .msCalendar, .msTasks:
                TextField("Microsoft desktop application (client) ID", text: $client)
                Button("Sign in with Microsoft…") {
                    Task {
                        working = true; defer { working = false }
                        do {
                            try await MicrosoftGraph.signIn(connection, client: client)
                            calendars = try await MicrosoftGraph.folders(connection)
                            location = calendars.first?["id"] as? String ?? ""
                            status = "Connected."
                        } catch { status = error.localizedDescription }
                    }
                }.disabled(client.isEmpty || working)
                Button("Update lists") {
                    Task {
                        working = true; defer { working = false }
                        do { calendars = try await MicrosoftGraph.folders(connection) } catch { status = error.localizedDescription }
                    }
                }
                if calendars.isEmpty { TextField("Connected list or calendar ID", text: $location) }
                else if connection == .msCalendar {
                    ForEach(calendars.compactMap { $0["id"] as? String }, id: \.self) { id in
                        let label = calendars.first { $0["id"] as? String == id }?["name"] as? String ?? id
                        Toggle(label, isOn: Binding(get: { MicrosoftGraph.selections(location).contains(id) }, set: { chosen in
                            var selection = Set(MicrosoftGraph.selections(location))
                            if chosen { selection.insert(id) } else { selection.remove(id) }
                            location = MicrosoftGraph.calendarSelection(Array(selection))
                        }))
                    }
                } else {
                    Picker("Sync from", selection: $location) {
                        ForEach(calendars.compactMap { row -> String? in row["id"] as? String }, id: \.self) { id in
                            Text(calendars.first { $0["id"] as? String == id }?[connection == .msTasks ? "displayName" : "name"] as? String ?? id).tag(id)
                        }
                    }
                }
                if connection == .msCalendar {
                    Picker("Date range", selection: $weeks) {
                        Text("Current week").tag(1); Text("Through next week").tag(2); Text("Through third week").tag(3)
                    }
                    Toggle("Accepted events only", isOn: $acceptedOnly)
                    Toggle("Remove events deleted in Outlook", isOn: $deleteCalendar)
                } else {
                    Toggle("Include completed tasks", isOn: $includeCompleted)
                    Toggle("Sync completion", isOn: $completionSync)
                    Toggle("Unlink tasks deleted in To Do", isOn: $unlinkTasks)
                }
            case .google, .googleTasks:
                TextField("Desktop OAuth client ID",text:$client)
                SecureField("Desktop client secret",text:$key)
                Button("Sign in with Google…") {
                    Task {
                        working = true; defer { working = false }
                        do {
                            try await GoogleCalendarAPI.signIn(client: client, secret: key, tasks: connection == .googleTasks)
                            key = ""
                            if connection == .google { calendars = try await GoogleCalendarAPI.calendars(); location = "primary" }
                            else { location = "@default" }
                            status = "Connected."
                        }
                        catch { status = error.localizedDescription }
                    }
                }.disabled(client.isEmpty || working)
                if connection == .googleTasks { TextField("Task list ID (or @default)", text: $location) }
                else if calendars.isEmpty { TextField("Calendar ID (primary by default)",text:$location) }
                else { Picker("Calendar",selection:$location) { Text("Primary").tag("primary"); ForEach(calendars.compactMap { $0["id"] as? String },id:\.self) { Text($0).tag($0) } } }
            case .obsidian:
                Button("Choose vault…") {
                    let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url { location = url.path; planner.defaults.set(location,forKey:"vault.path") }
                }
                if !location.isEmpty { Text(location).font(.caption).textSelection(.enabled) }
                Text("Sync Markdown note bodies in both directions. Filenames supply note titles.").foregroundStyle(.secondary)
            case .notes:
                TextField("Apple Notes folder name",text:$location)
                Text("Import unlocked notes from this folder. Optional write-back supports plain notes. Rich notes and attachments stay read-only.").foregroundStyle(.secondary)
            default:
                SecureField(connection == .ticktick ? "OAuth access token" : "Personal API token",text:$key)
                if connection == .trello {
                    SecureField("Trello API key", text: $trelloKey)
                    TextField("Trello board ID", text: $location)
                }
                if connection == .github { TextField("Repository (owner/name)", text: $location) }
                if connection == .asana { TextField("Asana project ID", text: $location) }
                if connection == .clickup { TextField("ClickUp list ID", text: $location) }
                if connection == .ticktick { TextField("TickTick project ID",text:$location) }
                if connection == .notion { TextField("Task data source ID (optional)",text:$location) }
                Text(connection == .notion ? "Import pages shared with your Notion integration." : connection == .linear ? "Sync assigned Linear issues and send completion changes back." : "Sync tasks from your connected account.").foregroundStyle(.secondary)
            }
            Toggle("Write supported edits back to " + connection.rawValue,isOn:$writeBack)
                .onChange(of:writeBack) { _,value in planner.defaults.set(value,forKey:"connection.write." + connection.rawValue) }
            Toggle("Sync every five minutes while LifeOS is open",isOn:$autoSync)
                .onChange(of:autoSync) { _,value in planner.defaults.set(value,forKey:"connection.auto." + connection.rawValue) }
            if let last = planner.lastRefresh[connection.rawValue] { Text("Last successful sync " + last.formatted(date:.abbreviated,time:.standard)).font(.caption).foregroundStyle(.secondary) }
            if let failure = planner.integrationErrors[connection.rawValue] { Text(failure).font(.caption).foregroundStyle(.red) }
            Button(working ? "Syncing…" : "Sync now") { Task { await sync() } }.disabled(working)
            if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
            if showPicker {
            Divider()
            Text("Google Calendar & Outlook").font(.headline)
            Text("Add the account to macOS Internet Accounts, enable Calendars, then select its calendars in Apple & iCloud.").foregroundStyle(.secondary)
            Button("Open Internet Accounts") { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!) }
            Text("Calendar subscription").font(.headline)
            TextField("https://… or webcal://…",text:$feed)
            Button("Subscribe in Calendar…") {
                guard var components = URLComponents(string:feed), ["https","webcal"].contains(components.scheme), components.host != nil else { status = "Enter a valid calendar feed URL."; return }
                components.scheme = "webcal"
                if let url = components.url { NSWorkspace.shared.open(url) }
            }.disabled(feed.isEmpty)
            }
        }.onChange(of:connection, initial:true) { _,value in
            autoSync = planner.defaults.bool(forKey:"connection.auto." + value.rawValue)
            writeBack = planner.defaults.object(forKey:"connection.write." + value.rawValue) as? Bool ?? [.obsidian,.todoist,.linear,.google].contains(value)
            if value == .google || value == .googleTasks { client = UserDefaults.standard.string(forKey: value == .googleTasks ? "google.tasks.client" : "google.client") ?? "" }
            calendars = []
            if [.msTasks, .msCalendar].contains(value) { client = UserDefaults.standard.string(forKey: value.rawValue + " client") ?? Bundle.main.object(forInfoDictionaryKey: "LifeOSMicrosoftClientID") as? String ?? "" }
            status = ""; key = ""; trelloKey = ""; location = planner.defaults.string(forKey:value == .obsidian ? "vault.path" : "connection.scope." + value.rawValue) ?? ""
        }
    }
    private func sync() async {
        working = true; defer { working = false }
        do {
            if connection == .trello && !trelloKey.isEmpty { try Vault.set(trelloKey, for: "Trello API key"); trelloKey = "" }
            if connection != .google && connection != .googleTasks && !key.isEmpty { try Vault.set(key,for:connection.rawValue); key = "" }
            if connection == .google && location.isEmpty { location = "primary" }
            planner.defaults.set(location,forKey:"connection.scope." + connection.rawValue)
            let count = try await ConnectorSync.synchronize(connection,scope:location,planner:planner)
            planner.didRefresh(connection.rawValue)
            status = "Synced \(count) items at \(Date.now.formatted(date:.omitted,time:.shortened))."
        } catch { status = error.localizedDescription; planner.integrationErrors[connection.rawValue] = status }
    }
}
@MainActor enum ConnectorSync {
    typealias Object = [String:Any]
    private static var running: Set<Connector> = []
    static func synchronize(_ service: Connector, scope: String, planner: Planner, client: ConnectorClient = ConnectorClient()) async throws -> Int {
        guard let workspace = planner.workspace else { throw PlannerError.message("Choose a workspace first.") }
        guard running.insert(service).inserted else { throw PlannerError.message("A sync is already running.") }
        defer { running.remove(service) }
        let microsoft = [.msCalendar, .msTasks].contains(service)
        let scopes = microsoft ? MicrosoftGraph.selections(scope) : [scope]
        guard !scopes.isEmpty else { throw PlannerError.message("Select at least one list or calendar.") }
        var client = client
        client.microsoftWeeks = planner.defaults.object(forKey: "ms.calendar.weeks") as? Int ?? 2
        client.microsoftAccepted = planner.defaults.bool(forKey: "ms.calendar.accepted")
        let mirrorCompletion = service != .msTasks || (planner.defaults.object(forKey: "ms.tasks.completionSync") as? Bool ?? true)
        let includeCompleted = service != .msTasks || (planner.defaults.object(forKey: "ms.tasks.completed") as? Bool ?? true)
        var entries: [ExternalEntry] = []
        for selection in scopes { entries += try await client.fetch(service, scope: selection) }
        let writable = planner.defaults.object(forKey:"connection.write." + service.rawValue) as? Bool ?? [.obsidian,.todoist,.linear,.google].contains(service)
        defer { planner.reloadDisk() }
        let local = Dictionary(try workspace.read().filter { $0.remote?.service == service.rawValue }.map { ($0.remote!.key,$0) },uniquingKeysWith:{ a,_ in a })
        var conflicts: [String] = []
        for var entry in entries {
            if let existing = local[entry.key], !mirrorCompletion { entry.item.completed = existing.completed }
            var incoming = RemoteFields(entry.item)
            if var item = local[entry.key], var baseline = item.remote?.snapshot {
                if !mirrorCompletion { baseline.complete = item.completed; incoming.complete = item.completed }
                if item.deleted { continue }
                let readOnly = entry.item.readOnly || !writable
                let changedMode = item.readOnly != readOnly || ([.google, .msCalendar].contains(service) && item.availableDuringEvent != entry.item.availableDuringEvent)
                item.readOnly = readOnly
                if [.google, .msCalendar].contains(service) { item.availableDuringEvent = entry.item.availableDuringEvent }
                let current = RemoteFields(item)
                if current == incoming { if baseline == incoming && !changedMode { continue } }
                else if current != baseline {
                    if incoming != baseline || item.readOnly { conflicts.append(item.title); continue }
                    let selection = microsoft ? String(entry.key.split(separator: "|", maxSplits: 1)[0]) : scope
                    try await client.push(service, entry:entry, local:item, scope:selection)
                    item.remote?.snapshot = current; try workspace.write(item); continue
                }
                incoming.apply(to:&item); item.remote?.snapshot = incoming; try workspace.write(item)
            } else {
                if !includeCompleted && entry.item.completed { continue }
                var item = entry.item
                item.readOnly = entry.item.readOnly || !writable
                item.remote = RemoteLink(service:service.rawValue,key:entry.key,snapshot:incoming)
                item.sourceName = service.rawValue
                try workspace.write(item)
            }
        }
        if microsoft && planner.defaults.bool(forKey: service == .msTasks ? "ms.tasks.deleteSync" : "ms.calendar.deleteSync") {
            let seen = Set(entries.map(\.key))
            let missing = local.values.filter { item in
                guard let link = item.remote else { return false }
                return !item.deleted && !seen.contains(link.key) && scopes.contains(String(link.key.split(separator: "|", maxSplits: 1).first ?? ""))
            }
            if !missing.isEmpty {
                let headers = try await client.microsoftHeaders(service)
                for var item in missing {
                    guard let link = item.remote, try await MicrosoftGraph.isDeleted(service, remote: link, headers: headers, session: client.session) else { continue }
                    if service == .msCalendar && RemoteFields(item) == link.snapshot { item.deleted = true }
                    item.remote = nil; item.sourceName = nil; item.readOnly = false; try workspace.write(item)
                }
            }
        }
        if !conflicts.isEmpty { throw PlannerError.message("Both copies changed. Preserved both versions for: " + conflicts.joined(separator:", ")) }
        return entries.count
    }
}

struct ConnectorClient {
    typealias Object = [String: Any]
    var session: URLSession = .shared
    var credential: (String) throws -> String = Vault.get
    var googleHeaders: () async throws -> [String: String] = GoogleCalendarAPI.headers
    var googleTaskHeaders: () async throws -> [String: String] = { try await GoogleCalendarAPI.headers(tasks: true) }
    var microsoftWeeks = 2
    var microsoftAccepted = false
    var microsoftHeaders: (Connector) async throws -> [String:String] = MicrosoftGraph.headers
    var notesScript: (String, [String]) throws -> NSAppleEventDescriptor = ConnectorClient.runNotesScript

    fileprivate func fetch(_ service: Connector, scope: String) async throws -> [ExternalEntry] {
        switch service {
        case .msTasks, .msCalendar: return try await MicrosoftGraph.fetch(service, scope: scope, headers: microsoftHeaders(service), session: session, weeks: microsoftWeeks, acceptedOnly: microsoftAccepted)
        case .trello: return try await fetchTrello(scope: scope)
        case .googleTasks: return try await fetchGoogleTasks(scope: scope)
        case .github, .asana, .clickup: return try await projectTasks(service, scope: scope)
        case .google: return try await GoogleCalendarAPI.events(scope, headers: try await googleHeaders(), session: session)
        case .obsidian:
            guard !scope.isEmpty else { throw PlannerError.message("Choose an Obsidian vault.") }
            let root = URL(fileURLWithPath:scope).standardizedFileURL
            guard let files = FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { throw PlannerError.message("Cannot open this vault.") }
            return try files.flatMap { value -> [ExternalEntry] in
                guard let url = value as? URL, url.pathExtension.lowercased() == "md", (try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])).isRegularFile == true, url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/") else { return [] }
                let text = try String(contentsOf:url,encoding:.utf8)
                let folder = url.deletingLastPathComponent().lastPathComponent
                var rows = [ExternalEntry(key:url.path,item:Item(kind:.note,title:url.deletingPathExtension().lastPathComponent,body:text,folder:folder))]
                var counts:[String:Int] = [:]
                for line in text.components(separatedBy:"\n") {
                    let value = line.trimmingCharacters(in:.whitespaces)
                    guard value.hasPrefix("- [ ] ") || value.hasPrefix("- [x] ") else { continue }
                    let title = String(value.dropFirst(6)); counts[title,default:0] += 1
                    let key = url.path + "|task|" + title + "|#"+String(counts[title]!)
                    rows.append(ExternalEntry(key:key,item:Item(kind:.task,title:title,completed:value.hasPrefix("- [x] "),folder:folder),aux:url.path))
                }
                return rows
            }
        case .notes:
            guard !scope.isEmpty else { throw PlannerError.message("Enter an Apple Notes folder name.") }
            return try appleNotes(scope)
        case .todoist:
            let objects = try await pages("https://api.todoist.com/api/v1/tasks",service:service)
            return objects.compactMap { o in
                guard let id = o["id"] as? String, let title = o["content"] as? String else { return nil }
                let due = o["due"] as? Object
                let day = due?["date"] as? String
                let dueTime = due?["datetime"] as? String
                return ExternalEntry(key:id,item:Item(kind:.task,title:title,body:o["description"] as? String ?? "",date:parseDate(dueTime ?? day),allDay:dueTime == nil && day?.count == 10,tags:o["labels"] as? [String] ?? []))
            }
        case .linear:
            var result: [ExternalEntry] = []; var cursor: String?
            repeat {
                let query = "query($cursor:String){viewer{assignedIssues(first:100,after:$cursor){nodes{id title description dueDate state{type} team{states{nodes{id type}}}} pageInfo{endCursor hasNextPage}}}}"
                let raw = try await linear(query,variables:cursor.map { ["cursor":$0] } ?? [:])
                guard let issues = (raw["viewer"] as? Object)?["assignedIssues"] as? Object, let nodes = issues["nodes"] as? [Object] else { throw PlannerError.message("Invalid Linear response.") }
                result += nodes.compactMap { o in
                    guard let id = o["id"] as? String, let title = o["title"] as? String else { return nil }
                    let done = (o["state"] as? Object)?["type"] as? String == "completed"
                    let states = ((o["team"] as? Object)?["states"] as? Object)?["nodes"] as? [Object] ?? []
                    let target = states.first { $0["type"] as? String == (done ? "unstarted" : "completed") }?["id"] as? String ?? ""
                    return ExternalEntry(key:id,item:Item(kind:.task,title:title,body:o["description"] as? String ?? "",date:parseDate(o["dueDate"] as? String),completed:done),aux:target)
                }
                let info = issues["pageInfo"] as? Object
                cursor = info?["hasNextPage"] as? Bool == true ? info?["endCursor"] as? String : nil
            } while cursor != nil
            return result
        case .ticktick:
            guard !scope.isEmpty else { throw PlannerError.message("Enter the project ID.") }
            let url = URL(string:"https://api.ticktick.com/open/v1/project/")!.appendingPathComponent(scope).appendingPathComponent("data")
            let object = try await NetworkJSON.request(url,headers:try headers(service), session: session) as? Object
            guard let list = object?["tasks"] as? [Object] else { throw PlannerError.message("Invalid TickTick project.") }
            return list.compactMap { o in
                guard let id = o["id"] as? String, let title = o["title"] as? String else { return nil }
                return ExternalEntry(key:scope + "/" + id,item:Item(kind:.task,title:title,body:o["content"] as? String ?? "",date:parseDate(o["dueDate"] as? String),completed:o["status"] as? Int == 2),aux:id)
            }
        case .notion:
            if !scope.isEmpty { return try await notionDatabase(scope) }
            let pages = try await pages("https://api.notion.com/v1/search",service:service)
            var result: [ExternalEntry] = []
            for page in pages {
                guard let id = page["id"] as? String, let props = page["properties"] as? [String:Object], let titleProp = props.values.first(where: { $0["type"] as? String == "title" }) else { continue }
                let title = richText(titleProp["title"])
                let blocks = try await self.pages("https://api.notion.com/v1/blocks/\(id)/children",service:service)
                let body = blocks.compactMap { block -> String? in
                    guard let type = block["type"] as? String, let data = block[type] as? Object else { return nil }
                    return richText(data["rich_text"])
                }.joined(separator:"\n")
                var item = Item(kind:.note,title:title.isEmpty ? "Untitled" : title,body:body,folder:"Notion"); item.readOnly = true
                result.append(ExternalEntry(key:id,item:item))
                for block in blocks where block["type"] as? String == "to_do" {
                    guard let blockID = block["id"] as? String, let todo = block["to_do"] as? Object else { continue }
                    let task = Item(kind:.task,title:richText(todo["rich_text"]),completed:todo["checked"] as? Bool ?? false,folder:title)
                    result.append(ExternalEntry(key:"todo|" + blockID,item:task))
                }
            }
            return result
        }
    }
    private func notionDatabase(_ scope:String) async throws -> [ExternalEntry] {
        let url = URL(string:"https://api.notion.com/v1/data_sources")!.appendingPathComponent(scope).appendingPathComponent("query")
        var entries:[ExternalEntry] = []; var cursor:String?
        repeat {
            let body:Object = cursor.map { ["start_cursor":$0] } ?? [:]
            let result = try await NetworkJSON.request(url,method:"POST",headers:try headers(.notion),body:body, session: session) as? Object
            guard let pages = result?["results"] as? [Object] else { throw PlannerError.message("Invalid Notion data source.") }
            for page in pages {
                guard let id = page["id"] as? String, let fields = page["properties"] as? [String:Object],
                      let titleField = fields.first(where:{ $0.value["type"] as? String == "title" }) else { continue }
                let check = fields.first(where:{ $0.value["type"] as? String == "checkbox" })
                let task = Item(kind:.task,title:richText(titleField.value["title"]),completed:check?.value["checkbox"] as? Bool ?? false,folder:"Notion")
                let names = try JSONEncoder().encode([titleField.key,check?.key ?? ""])
                entries.append(ExternalEntry(key:"database|" + id,item:task,aux:String(decoding:names,as:UTF8.self)))
            }
            cursor = result?["next_cursor"] as? String
        } while cursor != nil
        return entries
    }
    private func richText(_ value: Any?) -> String { (value as? [Object] ?? []).compactMap { $0["plain_text"] as? String }.joined() }
    func headers(_ service: Connector) throws -> [String:String] {
        let key = try credential(service.rawValue)
        var result = ["Authorization":[.linear, .clickup].contains(service) ? key : "Bearer " + key]
        if service == .notion { result["Notion-Version"] = "2025-09-03" }
        return result
    }
    private func pages(_ address: String, service: Connector) async throws -> [Object] {
        var entries: [Object] = []; var cursor: String?
        repeat {
            var url = URLComponents(string:address)!
            let search = address.hasSuffix("/search")
            var body: Object? = search ? ["filter":["property":"object","value":"page"]] : nil
            if let cursor {
                if search { body?["start_cursor"] = cursor }
                else { url.queryItems = [URLQueryItem(name:service == .notion ? "start_cursor" : "cursor",value:cursor)] }
            }
            let page = try await NetworkJSON.request(url.url!,method:search ? "POST" : "GET",headers:try headers(service),body:body, session: session) as? Object
            guard let values = page?["results"] as? [Object] else { throw PlannerError.message("Invalid \(service.rawValue) response.") }
            entries += values; cursor = page?["next_cursor"] as? String
        } while cursor != nil
        return entries
    }
    private func linear(_ query: String, variables: Object) async throws -> Object {
        let result = try await NetworkJSON.request(URL(string:"https://api.linear.app/graphql")!,method:"POST",headers:try headers(.linear),body:["query":query,"variables":variables], session: session) as? Object
        guard result?["errors"] == nil, let data = result?["data"] as? Object else { throw PlannerError.message("Linear could not complete this request.") }
        return data
    }
    fileprivate func push(_ service: Connector, entry: ExternalEntry, local: Item, scope: String) async throws {
        let d = URL(string:"https://api.todoist.com/api/v1/tasks")!.appendingPathComponent(entry.key)
        switch service {
        case .msTasks, .msCalendar: try await MicrosoftGraph.push(service, scope: scope, local: local, entry: entry, headers: microsoftHeaders(service), session: session)
        case .trello: try await pushTrello(entry: entry, item: local)
        case .googleTasks: try await pushGoogleTask(entry: entry, item: local, scope: scope)
        case .github, .asana, .clickup: try await pushProjectTask(service, entry: entry, item: local, scope: scope)
        case .google: try await GoogleCalendarAPI.push(local,entry:entry, headers: try await googleHeaders(), session: session)
        case .obsidian:
            if entry.item.kind == .task {
                guard local.title == entry.item.title, let count = entry.key.components(separatedBy:"|#").last.flatMap(Int.init) else { throw PlannerError.message("Rename this checkbox in Obsidian.") }
                let url = URL(fileURLWithPath:entry.aux); let text = try String(contentsOf:url,encoding:.utf8)
                var lines = text.components(separatedBy:"\n"); var occurrence = 0
                for index in lines.indices {
                    let trimmed = lines[index].trimmingCharacters(in:.whitespaces)
                    guard trimmed == "- [ ] " + local.title || trimmed == "- [x] " + local.title else { continue }
                    occurrence += 1; guard occurrence == count else { continue }
                    let indent = lines[index].prefix(while:{ $0.isWhitespace })
                    lines[index] = indent + (local.completed ? "- [x] " : "- [ ] ") + local.title
                    try lines.joined(separator:"\n").write(to:url,atomically:true,encoding:.utf8); return
                }
                throw PlannerError.message("The checkbox moved or changed. Sync again.")
            }
            guard local.title == entry.item.title else { throw PlannerError.message("Rename the Markdown file in Obsidian to change its title.") }
            let url = URL(fileURLWithPath:entry.key)
            guard try String(contentsOf:url,encoding:.utf8) == entry.item.body else { throw WorkspaceError.conflict }
            try local.body.write(to:url,atomically:true,encoding:.utf8)
        case .todoist:
            let dueChanged = local.date != entry.item.date || local.allDay != entry.item.allDay
            if local.title != entry.item.title || local.body != entry.item.body || dueChanged {
                var change: Object = ["content":local.title,"description":local.body]
                if dueChanged {
                    if let date = local.date {
                        if local.allDay { change["due_date"] = Item.dayKey(date) }
                        else { change["due_datetime"] = date.ISO8601Format() }
                    } else { change["due_string"] = "no date" }
                }
                _ = try await NetworkJSON.request(d,method:"POST",headers:try headers(service),body:change, session: session)
            }
            if local.completed != entry.item.completed { _ = try await NetworkJSON.request(d.appendingPathComponent(local.completed ? "close" : "reopen"),method:"POST",headers:try headers(service), session: session) }
        case .linear:
            var input: Object = [:]
            guard local.title == entry.item.title, local.body == entry.item.body, local.date == entry.item.date else { throw PlannerError.message("Edit Linear issue details in Linear. LifeOS syncs completion.") }
            if local.completed != entry.item.completed {
                guard !entry.aux.isEmpty else { throw PlannerError.message("No matching workflow state in this Linear team.") }; input["stateId"] = entry.aux
            }
            let data = try await linear("mutation($id:String!,$input:IssueUpdateInput!){issueUpdate(id:$id,input:$input){success}}",variables:["id":entry.key,"input":input])
            guard (data["issueUpdate"] as? Object)?["success"] as? Bool == true else { throw PlannerError.message("Linear did not apply this change.") }
        case .ticktick:
            let root = URL(string:"https://api.ticktick.com/open/v1")!
            var body: Object = ["id":entry.aux,"projectId":scope,"title":local.title,"content":local.body,"status":local.completed ? 2 : 0]
            body["dueDate"] = local.date?.ISO8601Format() as Any? ?? NSNull()
            _ = try await NetworkJSON.request(root.appendingPathComponent("task").appendingPathComponent(entry.aux),method:"POST",headers:try headers(service),body:body, session: session)
        case .notes:
            guard !entry.item.readOnly else { throw PlannerError.message("Edit rich Apple Notes in Notes.") }
            func escaped(_ s:String) -> String { s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;") }
            let html = ([local.title] + local.body.components(separatedBy:"\n")).map { "<div>" + escaped($0) + "</div>" }.joined()
            _ = try notesScript("""
            on lifeos(args)
                set noteID to item 1 of args
                set expected to item 2 of args
                set replacement to item 3 of args
                tell application "Notes"
                    set n to note id noteID
                    if (body of n as text) is not expected then error "The Apple note changed. Sync again."
                    set body of n to replacement
                end tell
            end lifeos
            """,[entry.key,entry.aux,html])
        case .notion:
            guard entry.item.kind == .task, let id = entry.key.split(separator:"|").last else { throw PlannerError.message("Edit page content in Notion.") }
            if entry.key.hasPrefix("database|") {
                let names = try JSONDecoder().decode([String].self,from:Data(entry.aux.utf8))
                var fields:Object = [names[0]:["title":[["text":["content":local.title]]]]]
                if !names[1].isEmpty { fields[names[1]] = ["checkbox":local.completed] }
                let url = URL(string:"https://api.notion.com/v1/pages")!.appendingPathComponent(String(id))
                _ = try await NetworkJSON.request(url,method:"PATCH",headers:try headers(.notion),body:["properties":fields], session: session); return
            }
            let url = URL(string:"https://api.notion.com/v1/blocks")!.appendingPathComponent(String(id))
            _ = try await NetworkJSON.request(url,method:"PATCH",headers:try headers(.notion),body:["to_do":["checked":local.completed]], session: session)

        }
    }
    func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let instant = try? Date(value,strategy:.iso8601) { return instant }
        let format = DateFormatter(); format.locale = Locale(identifier:"en_US_POSIX")
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss.SSSZ","yyyy-MM-dd"] {
            format.dateFormat = pattern; if let date = format.date(from:value) { return date }
        }
        return nil
    }
    private func appleNotes(_ folder: String) throws -> [ExternalEntry] {
        // Supply the folder as an Apple-event argument, separate from the script source.
        let source = """
        on lifeos(argv)
            set folderName to item 1 of argv
            tell application "Notes"
                set resultRows to {}
                repeat with f in (every folder whose name is folderName)
                    repeat with n in notes of f
                        if not (password protected of n) then set end of resultRows to {id of n, name of n, plaintext of n, body of n, count of attachments of n}
                    end repeat
                end repeat
                return resultRows
            end tell
        end lifeos
        """
        let rows = try notesScript(source,[folder])
        guard rows.numberOfItems > 0 else { return [] }
        return (1...rows.numberOfItems).compactMap { i in
            guard let row = rows.atIndex(i), let id = row.atIndex(1)?.stringValue, let title = row.atIndex(2)?.stringValue else { return nil }
            var lines = (row.atIndex(3)?.stringValue ?? "").components(separatedBy:"\n")
            if lines.first == title { lines.removeFirst() }
            let html = row.atIndex(4)?.stringValue ?? ""
            var note = Item(kind:.note,title:title,body:lines.joined(separator:"\n"),folder:folder)
            let markup = html.replacingOccurrences(of:#"</?(?:div|br|p|h1)(?:\s*/?)>"#,with:"",options:[.regularExpression,.caseInsensitive])
            note.readOnly = (row.atIndex(5)?.int32Value ?? 0) > 0 || markup.contains("<")
            return ExternalEntry(key:id,item:note,aux:html)
        }
    }
    static func runNotesScript(_ source:String,_ args:[String]) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass:AEEventClass(kASAppleScriptSuite),eventID:AEEventID(kASSubroutineEvent),targetDescriptor:nil,returnID:AEReturnID(kAutoGenerateReturnID),transactionID:AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string:"lifeos"),forKeyword:AEKeyword(keyASSubroutineName))
        let values = NSAppleEventDescriptor.list()
        for (index,value) in args.enumerated() { values.insert(NSAppleEventDescriptor(string:value),at:index+1) }
        let arguments = NSAppleEventDescriptor.list(); arguments.insert(values,at:1); event.setParam(arguments,forKeyword:keyDirectObject)
        var error: NSDictionary?
        guard let result = NSAppleScript(source:source)?.executeAppleEvent(event,error:&error), error == nil else { throw PlannerError.message(error?[NSAppleScript.errorMessage] as? String ?? "Apple Notes access is unavailable.") }
        return result
    }
}

struct IntegrationCatalog: View {
    @EnvironmentObject var planner: Planner
    @State private var selected: Connector?
    @State private var query = ""
    @State private var webhookSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PlannerSheetHeader(title: selected?.rawValue ?? "Integrations", icon: "square.grid.3x3", escapeCloses: true)
            if let selected {
                Button { self.selected = nil } label: { Label("All integrations", systemImage: "chevron.left") }
                ScrollView {
                    IntegrationSettings(initial: selected, showPicker: false)
                        .id(selected).plannerCard().padding(2)
                }
            } else {
                TextField("Search integrations", text: $query).textFieldStyle(.roundedBorder)
                ScrollView {
                    let groups: [(String, [Connector], String)] = [
                        ("Calendars", [.msCalendar, .google], "calendar"),
                        ("Task lists", [.msTasks, .googleTasks, .todoist, .ticktick], "checklist"),
                        ("Projects", [.asana, .clickup, .github, .linear, .trello], "square.stack.3d.up"),
                        ("Notes", [.notes, .notion, .obsidian], "note.text")
                    ]
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(groups, id: \.0) { name, connectors, icon in
                            let visible = connectors.filter { matches($0.rawValue) }
                            if !visible.isEmpty {
                                Text(name).font(.headline)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 156))], spacing: 8) {
                                    ForEach(visible, id: \.self) { service in
                                        Button { selected = service } label: { tile(service.rawValue, icon: icon) }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        if matches("Webhooks") {
                            Text("Automation").font(.headline)
                            Button { webhookSettings = true } label: { tile("Webhooks", icon: "arrow.down.to.line") }.buttonStyle(.plain)
                        } else if !Connector.allCases.contains(where: { matches($0.rawValue) }) {
                            ContentUnavailableView.search(text: query)
                        }
                    }.padding(2)
                }
            }
        }.padding(16).frame(width: 630, height: 540).modifier(PlannerSurface())
            .sheet(isPresented: $webhookSettings) { SharedListSettings(initialSection: "Webhooks").environmentObject(planner) }
    }

    private func matches(_ name: String) -> Bool { query.isEmpty || name.localizedCaseInsensitiveContains(query) }

    private func tile(_ name: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.mint)
            Text(name).font(.callout.weight(.medium))
            Spacer(minLength: 0)
        }.padding(12).frame(maxWidth: .infinity, minHeight: 58).background(soft, in: RoundedRectangle(cornerRadius: 10))
    }
}
