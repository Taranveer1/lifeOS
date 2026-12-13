import AppKit
import CryptoKit
import SwiftUI

struct SharedTaskFields: Codable, Equatable {
    var title: String
    var body: String
    var completed: Bool
    var deleted: Bool
    var estimatedMinutes: Int?
    var date: Date?
    var repeatRule: RepeatRule?
    var dueDay: String?
    var referenceURLs: [URL]?
    var allDay: Bool?
    var plannedDay: String?
    var boardPlacement: BoardPlacement?
    var subtasks: [Subtask]?
    var tags: [String]?
    var priority: Int?
    var archivedAt: Date?
    var completedAt: Date?

    init(_ item: Item) {
        title = item.title; body = item.body; completed = item.completed; deleted = item.deleted
        repeatRule = item.repeatRule == .none ? nil : item.repeatRule
        dueDay = item.allDay ? item.date.map { Item.dayKey($0) } : nil
        referenceURLs = item.referenceURLs
        estimatedMinutes = item.estimatedMinutes; date = item.allDay ? nil : item.date; allDay = item.allDay ? true : nil
        plannedDay = item.plannedDay; boardPlacement = item.boardPlacement
        subtasks = item.subtasks.isEmpty ? nil : item.subtasks; tags = item.tags.isEmpty ? nil : item.tags
        priority = item.priority == 0 ? nil : item.priority; archivedAt = item.archivedAt; completedAt = item.completedAt
    }

    func apply(to item: inout Item) {
        item.title = title; item.body = body; item.completed = completed; item.deleted = deleted
        item.repeatRule = repeatRule ?? .none
        item.referenceURLs = referenceURLs
        item.estimatedMinutes = estimatedMinutes; item.date = dueDay.flatMap { FoodDate.parse($0) } ?? date; item.allDay = allDay ?? false
        item.plannedDay = plannedDay; item.boardPlacement = boardPlacement; item.subtasks = subtasks ?? []
        item.tags = tags ?? []; item.priority = priority ?? 0; item.archivedAt = archivedAt; item.completedAt = completedAt
    }
}

struct SharedRevision: Codable, Equatable {
    var list: URL
    var key: UUID
    var version: Int
    var snapshot: SharedTaskFields
}

struct SharedList: Codable, Equatable {
    let url: URL
    let name: String
    let owner: Bool
    var accountEmail: String? = nil
    var credentialKey: String { "shared-list " + url.absoluteString }
}

private struct SharedRow: Decodable {
    let id: UUID
    let version: Int
    let data: SharedTaskFields
}

private struct SharedPage: Decodable {
    let name: String
    let tasks: [SharedRow]
}

enum ListService {
    private static func stableID(_ label: String) -> UUID {
        let digest = SHA256.hash(data: Data(label.utf8))
        return Data(digest.prefix(16)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    static func address(_ raw: String) throws -> URL {
        guard let parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let url = parts.url, let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
        else { throw PlannerError.message("Use an HTTPS server address or localhost.") }
        return url
    }

    static func call(_ url: URL, key: String, method: String = "GET", body: [String:Any]? = nil) async throws -> [String:Any] {
        guard let result = try await NetworkJSON.request(url, method: method, headers: ["Authorization": "Bearer " + key], body: body) as? [String:Any]
        else { throw PlannerError.message("The list server returned an unreadable response.") }
        return result
    }

    static func decoded<T: Decodable>(_ value: Any, as type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }

    static func invitation(_ list: SharedList) throws -> String {
        var parts = URLComponents(url: list.url, resolvingAgainstBaseURL: false)!
        parts.fragment = try Vault.get(list.credentialKey + " editor")
        return parts.url!.absoluteString
    }

    static func create(server: String, key: String, name: String) async throws -> SharedList {
        let base = try address(server).appendingPathComponent("lists")
        let result = try await call(base, key: key, method: "POST", body: ["name": name])
        guard let id = result["id"] as? String, UUID(uuidString: id) != nil, let owner = result["owner"] as? String,
              let editor = result["editor"] as? String else { throw PlannerError.message("Could not create the list.") }
        let list = SharedList(url: base.appendingPathComponent(id), name: name, owner: true)
        try Vault.set(owner, for: list.credentialKey)
        try Vault.set(editor, for: list.credentialKey + " editor")
        return list
    }

    static func join(invite: String, names: Set<String>) async throws -> SharedList {
        guard var parts = URLComponents(string: invite.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = parts.fragment, !key.isEmpty else { throw PlannerError.message("Paste a complete invitation link.") }
        parts.fragment = nil
        let url = try address(parts.string ?? "")
        guard UUID(uuidString: url.lastPathComponent) != nil, url.deletingLastPathComponent().lastPathComponent == "lists"
        else { throw PlannerError.message("Invalid list invitation.") }
        let page = try decoded(try await call(url, key: key), as: SharedPage.self)
        var name = page.name
        var suffix = 1
        while names.contains(name) { suffix += 1; name = page.name + " (" + String(suffix) + ")" }
        let list = SharedList(url: url, name: name, owner: false)
        // Anyone holding an editor invitation can forward it.
        try Vault.set(key, for: list.credentialKey + " editor")
        return list
    }

    @MainActor static func sync(_ list: SharedList, workspace: Workspace, credential: String? = nil) async throws {
        let key = try credential ?? Vault.get(list.credentialKey + (list.owner ? "" : " editor"))
        let page = try decoded(try await call(list.url, key: key), as: SharedPage.self)
        let local = try workspace.read(requireDownloaded: true)
        let remote = Dictionary(page.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var known = Set<UUID>()
        for var item in local where item.kind == .task && item.apple == nil && item.remote == nil {
            let link = item.sharedRevision
            guard link?.list == list.url || (link == nil && item.folder == list.name && !item.deleted) else { continue }
            let id = link?.key ?? item.id
            known.insert(id)
            var fields = SharedTaskFields(item)
            if item.folder != list.name { fields.deleted = true }
            let row = remote[id]
            if let row, row.data != fields, link?.snapshot != fields, row.version != link?.version {
                // Preserve an offline edit as a separate card before accepting the other editor's version.
                var fork = item
                fork.id = stableID("conflict|" + list.url.absoluteString + "|" + item.id.uuidString + "|" + String(item.revision))
                fork.sharedRevision = nil; fork.revision = 0; fork.deleted = false
                fork.title += " (conflicting edit)"
                if !local.contains(where: { $0.id == fork.id }) { _ = try workspace.write(fork) }
            } else if row?.data != fields && (link == nil || fields != link?.snapshot) {
                let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fields))
                let target = list.url.appendingPathComponent("tasks").appendingPathComponent(id.uuidString.lowercased())
                let result = try await call(target, key: key, method: "PUT", body: ["version": link?.version ?? 0, "data": data])
                guard let version = result["version"] as? Int else { throw PlannerError.message("Missing sync revision.") }
                item.sharedRevision = item.folder == list.name ? SharedRevision(list: list.url, key: id, version: version, snapshot: fields) : nil
                _ = try workspace.write(item)
                continue
            }
            if let row {
                if row.version == link?.version && row.data == fields && item.folder == list.name { continue }
                if item.folder != list.name && row.data.deleted { item.sharedRevision = nil }
                else {
                    row.data.apply(to: &item)
                    item.sharedRevision = SharedRevision(list: list.url, key: id, version: row.version, snapshot: row.data)
                }
                _ = try workspace.write(item)
            }
        }
        for row in page.tasks where !known.contains(row.id) && !row.data.deleted {
            var item = Item(kind: .task, title: row.data.title, folder: list.name)
            item.id = stableID("task|" + list.url.absoluteString + "|" + row.id.uuidString)
            row.data.apply(to: &item)
            item.sharedRevision = SharedRevision(list: list.url, key: row.id, version: row.version, snapshot: row.data)
            _ = try workspace.write(item)
        }
    }
}

extension Planner {
    private var listsKey: String { "shared.lists." + workspacePath }
    var sharedLists: [SharedList] {
        (try? JSONDecoder().decode([SharedList].self, from: defaults.data(forKey: listsKey) ?? Data())) ?? []
    }
    func rememberList(_ list: SharedList, select: Bool = true) throws {
        guard !sharedLists.contains(where: { $0.url == list.url || $0.name == list.name }) else { throw PlannerError.message("This list is already connected.") }
        if !list.name.isEmpty && !folderNames.contains(list.name) { _ = try workspace?.write(Item(kind: .note, title: list.name, groupType: "Folder")) }
        defaults.set(try JSONEncoder().encode(sharedLists + [list]), forKey: listsKey)
        reloadDisk()
        if select { boardList = list.name; navigate(.plan) }
    }

    func syncPaused(for list: SharedList) -> Bool {
        defaults.bool(forKey: "list.paused." + workspacePath + list.url.absoluteString)
    }

    func setSyncPaused(_ paused: Bool, for list: SharedList) {
        defaults.set(paused, forKey: "list.paused." + workspacePath + list.url.absoluteString)
        objectWillChange.send()
        if !paused { Task { await syncSharedLists() } }
    }

    func syncSharedLists() async {
        guard !syncingLists, let workspace, listAccount != nil || !sharedLists.isEmpty else { return }
        let initialAccount = listAccount
        syncingLists = true
        defer { syncingLists = false; reloadDisk() }
        if let account = listAccount {
            do {
                if account.server.host == "127.0.0.1", account.server.port == defaults.integer(forKey: "lists.host.port") { _ = try await ListHost.shared.start(defaults: defaults) }
                try await discoverLists(account, workspace: workspace)
                guard self.workspace?.url == workspace.url, listAccount == initialAccount else { return }
                try await enrollPersonalLists(account, workspace: workspace)
                integrationErrors.removeValue(forKey: "List account")
            }
            catch { integrationErrors["List account"] = error.localizedDescription }
        }
        for list in sharedLists where !syncPaused(for: list) {
            guard self.workspace?.url == workspace.url, listAccount == initialAccount else { return }
            do {
                if list.owner && list.url.host == "127.0.0.1" && list.url.port == defaults.integer(forKey: "lists.host.port") {
                    _ = try await ListHost.shared.start(defaults: defaults)
                }
                try await ListService.sync(list, workspace: workspace, credential: key(for: list))
                integrationErrors.removeValue(forKey: list.name)
                didRefresh(list.name)
            }
            catch { integrationErrors[list.name] = error.localizedDescription }
        }
        if let account = listAccount, account == initialAccount, self.workspace?.url == workspace.url {
            do { try await syncFocusHistory(account, workspace: workspace) }
            catch { integrationErrors["List account"] = error.localizedDescription }
        }
    }
}

struct SharedListSettings: View {
    var initialSection = "Sharing"
    var initialList: String?
    @EnvironmentObject var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @State private var mode = "Share"
    @State private var server = ""
    @State private var admin = ""
    @State private var invitation = ""
    @State private var name = ""
    @State private var status = ""
    @State private var busy = false
    @State private var activeList: SharedList?
    @State private var section = "Sharing"
    @State private var online = false
    @State private var hookStatus = ""
    @State private var hookErrors: [String] = []
    @State private var memberEmail = ""
    @State private var members: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            PlannerSheetHeader(title: activeList?.name ?? (mode == "Join" ? "Join a list" : "Share a list"), icon: "person.2", escapeCloses: true)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) { sharingControls }.plannerCard()
                    ListAccountSettings(server: $server, creationKey: $admin, invitation: invitation).plannerCard()
                    if let error = planner.integrationErrors["List account"] { Text(error).font(.caption).foregroundStyle(.red) }
                }.padding(16).disabled(busy)
            }.background(soft.opacity(0.5))
            if busy || !status.isEmpty {
                Divider()
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(status).font(.callout).textSelection(.enabled)
                    Spacer()
                }.padding(12)
            }
        }.plannerSheetSize(width: 510, height: 490)
            .onAppear {
                section = initialSection
                if let pending = planner.pendingListInvitation {
                    mode = "Join"; invitation = pending; planner.pendingListInvitation = nil
                } else {
                    name = initialList ?? ""
                    activeList = initialList.flatMap { selected in planner.sharedLists.first { $0.name == selected } } ?? (initialSection == "Webhooks" ? planner.sharedLists.first(where: { $0.owner }) : nil)
                }
                server = planner.listAccount?.server.absoluteString ?? ""
            }
            .modifier(PlannerSurface())
    }

    @ViewBuilder private var sharingControls: some View {
        if let list = activeList {
            if planner.sharedLists.count > 1 {
                Menu("Switch list") { ForEach(planner.sharedLists, id: \.url) { choice in
                    Button(choice.name.isEmpty ? "Unfiled" : choice.name) { activeList = choice; hookStatus = ""; hookErrors = []; members = [] }
                } }
            }
            if list.owner {
                PlannerTabs(label: "List settings", choices: ["Sharing", "Webhooks"], selection: $section)
            }
            if section == "Sharing" || !list.owner {
                Text("Anyone with the invitation can edit tasks in this list.").font(.callout)
                if list.owner || list.accountEmail == nil || !list.owner && (try? Vault.contains(list.credentialKey + " editor")) == true {
                    Button("Copy invitation") { run {
                        if list.owner, try !Vault.contains(list.credentialKey + " editor") {
                            let result = try await ownerCall(list, "invites", [:])
                            guard let key = result["editor"] as? String else { throw PlannerError.message("Invalid invitation response.") }
                            try Vault.set(key, for: list.credentialKey + " editor")
                        }
                        copy(try ListService.invitation(list)); status = "Invitation copied."
                    } }.buttonStyle(PlannerActionStyle(primary: true))
                }
                if list.owner {
                    DisclosureGroup("Invitation settings") {
                        Button("Replace invitation and revoke existing editors") { run {
                            let result = try await ownerCall(list, "invitation", [:])
                            guard let key = result["editor"] as? String else { throw PlannerError.message("Invalid invitation response.") }
                            try Vault.set(key, for: list.credentialKey + " editor"); status = "Previous editor access revoked."
                        } }
                    }
                    DisclosureGroup("Manage account access") {
                        TextField("Member email", text: $memberEmail)
                        HStack {
                            Button("Add editor") { run { try await changeMember(list, method: "POST") } }
                            Button("Remove account access") { run { try await changeMember(list, method: "DELETE") } }
                        }.disabled(memberEmail.isEmpty)
                        Button("Show members") { run { try await loadMembers(list) } }
                        ForEach(members, id: \.self) { Text($0).font(.caption) }
                    }
                }
            } else if list.owner {
                Text("Incoming webhooks").font(.headline)
                if !hookStatus.isEmpty { Text(hookStatus).font(.caption) }
                DisclosureGroup("Recent delivery errors") {
                    if hookErrors.isEmpty { Text("No recorded delivery errors.").font(.caption) }
                    ForEach(Array(hookErrors.enumerated()), id: \.offset) { _, message in Text(message).font(.caption) }
                    Button("Refresh") { run { try await inspectHook(list) } }
                }.task(id: list.url) { do { try await inspectHook(list) } catch { status = error.localizedDescription } }
                Button("Enable or rotate webhook secret") { run {
                    let result = try await ownerCall(list, "webhook", ["enabled": true])
                    guard let secret = result["secret"] as? String else { throw PlannerError.message("Missing webhook secret.") }
                    try Vault.set(secret, for: list.credentialKey + " hook"); try await inspectHook(list); status = "Webhook enabled."
                } }
                HStack {
                    Button("Copy URL") { copy(list.url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("hooks").appendingPathComponent(list.url.lastPathComponent).absoluteString); status = "Webhook URL copied." }
                    Button("Copy secret") { run { copy(try Vault.get(list.credentialKey + " hook")); status = "Signing secret copied." } }
                    Button("Disable webhook") { run {
                        _ = try await ownerCall(list, "webhook", ["enabled": false])
                        try Vault.set("", for: list.credentialKey + " hook"); try await inspectHook(list); status = "Webhook disabled."
                    } }
                }
                Text("POST a create action and title. Optional fields include id, description, due_date, estimate (minutes), and url. Send the secret in x-blitzit-secret.").font(.caption)
            }
            Divider()
            DisclosureGroup("Sync on this Mac") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Sync this list on this Mac", isOn: Binding(get: { !planner.syncPaused(for: list) }, set: { planner.setSyncPaused(!$0, for: list) }))
                    HStack {
                        Button("Sync now") { run { await planner.syncSharedLists(); status = planner.integrationErrors[list.name] ?? "Synced." } }
                            .disabled(planner.syncPaused(for: list) || planner.syncingLists)
                        if let last = planner.lastRefresh[list.name] { Text("Updated " + last.formatted(date: .omitted, time: .shortened)).font(.caption) }
                    }
                    if let error = planner.integrationErrors[list.name] { Text(error).foregroundStyle(.red) }
                }.padding(.vertical, 6)
            }
            if initialSection != "Webhooks" {
                Button("Share or join another list") { activeList = nil; name = ""; members = []; status = "" }.buttonStyle(.link)
            }
        } else {
            Picker("Action", selection: $mode) { Text("Share a list").tag("Share"); Text("Join a list").tag("Join") }.pickerStyle(.segmented)
            if mode == "Share" {
                HStack {
                    TextField("List name", text: $name)
                    if !planner.folderNames.isEmpty {
                        Menu("Choose list") { ForEach(planner.folderNames, id: \.self) { folder in Button(folder) {
                            name = folder; activeList = planner.sharedLists.first { $0.name == folder }
                        } } }
                    }
                }
                if planner.listAccount == nil {
                    Picker("Server", selection: $online) { Text("This Mac").tag(false); Text("Online server").tag(true) }
                    if online {
                        TextField("HTTPS server URL", text: $server)
                        SecureField("Server creation key", text: $admin)
                    } else {
                        Text("Available on this Mac. Choose an online server to invite other devices or connect Zapier and Make.").font(.caption)
                    }
                }
                Text("Shares local tasks in this list, including notes and subtasks. Connected provider tasks and attachments stay on this Mac.").font(.caption)
                Button("Share list") { run {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty, !planner.sharedLists.contains(where: { $0.name == title }) else { throw PlannerError.message("Choose an unshared list.") }
                    let account = planner.listAccount
                    var host = (server, admin)
                    if let account { host = (account.server.absoluteString, try Vault.get(account.vaultKey)) }
                    else if !online { host = try await ListHost.shared.start(defaults: planner.defaults) }
                    var list = try await ListService.create(server: host.0, key: host.1, name: title)
                    list.accountEmail = account?.email
                    try planner.rememberList(list); activeList = list; admin = ""; await planner.syncSharedLists()
                } }.buttonStyle(PlannerActionStyle(primary: true)).disabled(name.isEmpty || (planner.listAccount == nil && online && (server.isEmpty || admin.isEmpty)))
            } else {
                SecureField("Invitation link", text: $invitation)
                Button("Join list") { run {
                    var list = try await ListService.join(invite: invitation, names: Set(planner.folderNames))
                    if let account = planner.listAccount, account.ownsURL(list.url) {
                        _ = try await ListService.call(list.url.appendingPathComponent("join"), key: Vault.get(account.vaultKey), method: "POST", body: ["invitation": try Vault.get(list.credentialKey + " editor")])
                        list.accountEmail = account.email
                    }
                    try planner.rememberList(list); activeList = list; invitation = ""; await planner.syncSharedLists()
                } }.buttonStyle(PlannerActionStyle(primary: true)).disabled(invitation.isEmpty)
            }
        }
    }

    private func inspectHook(_ list: SharedList) async throws {
        let result = try await ListService.call(list.url.appendingPathComponent("webhook"), key: planner.key(for: list))
        hookStatus = result["enabled"] as? Bool == true ? "Enabled" : "Disabled"
        hookErrors = (result["errors"] as? [[String:Any]] ?? []).compactMap { row in
            guard let at = row["at"] as? Double, let detail = row["detail"] as? String else { return nil }
            return Date(timeIntervalSince1970: at).formatted() + " · " + detail
        }
    }

    private func loadMembers(_ list: SharedList) async throws {
        let result = try await ListService.call(list.url.appendingPathComponent("members"), key: planner.key(for: list))
        members = (result["members"] as? [[String:String]] ?? []).compactMap { row in
            row["email"].map { $0 + " · " + (row["role"] ?? "editor") }
        }
    }

    private func changeMember(_ list: SharedList, method: String) async throws {
        _ = try await ListService.call(list.url.appendingPathComponent("members"), key: planner.key(for: list), method: method, body: ["email": memberEmail])
        memberEmail = ""; try await loadMembers(list)
    }

    private func ownerCall(_ list: SharedList, _ path: String, _ body: [String:Any]) async throws -> [String:Any] {
        try await ListService.call(list.url.appendingPathComponent(path), key: planner.key(for: list), method: "POST", body: body)
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true; status = ""
        Task { defer { busy = false }; do { try await action() } catch { status = error.localizedDescription } }
    }

    private func copy(_ value: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string) }
}
