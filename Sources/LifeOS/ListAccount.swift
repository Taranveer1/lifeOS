import SwiftUI

struct ListAccount: Codable, Equatable {
    var server: URL
    var email: String
    var vaultKey: String { "List account " + server.absoluteString + " " + email }
    func ownsURL(_ url: URL) -> Bool {
        url.deletingLastPathComponent().deletingLastPathComponent().standardized == server.standardized ||
        url.deletingLastPathComponent().deletingLastPathComponent().absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

extension Planner {
    var listAccount: ListAccount? {
        get { (try? JSONDecoder().decode(ListAccount.self, from: defaults.data(forKey: "list.account." + workspacePath) ?? Data())) }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "list.account." + workspacePath); objectWillChange.send() }
    }

    func discoverLists(_ account: ListAccount, workspace: Workspace) async throws {
        struct Membership: Decodable { var id: UUID; var name: String; var role: String; var personalFolder: String? }
        let result = try await ListService.call(account.server.appendingPathComponent("memberships"), key: Vault.get(account.vaultKey))
        let members = try ListService.decoded(result["lists"] ?? [], as: [Membership].self)
        guard listAccount == account, self.workspace?.url == workspace.url else { return }
        for member in members {
            let url = account.server.appendingPathComponent("lists").appendingPathComponent(member.id.uuidString.lowercased())
            if sharedLists.contains(where: { $0.url == url }) { continue }
            var name = member.personalFolder ?? member.name, suffix = 1
            let occupied = Set(folderNames + sharedLists.map(\.name) + (active.contains { $0.kind == .task && $0.folder.isEmpty } ? [""] : []))
            while occupied.contains(name) && (member.personalFolder == nil || !personalListSyncEnabled || sharedLists.contains { $0.name == name }) { suffix += 1; name = member.name + " (" + String(suffix) + ")" }
            try rememberList(SharedList(url: url, name: name, owner: member.role == "owner", accountEmail: account.email), select: false)
        }
    }

    var personalListSyncEnabled: Bool {
        get {
            guard let account = listAccount else { return false }
            return defaults.bool(forKey: "sync.personal." + workspacePath + account.vaultKey)
        }
        set {
            guard let account = listAccount else { return }
            defaults.set(newValue, forKey: "sync.personal." + workspacePath + account.vaultKey)
            objectWillChange.send()
        }
    }

    func enrollPersonalLists(_ account: ListAccount, workspace: Workspace) async throws {
        guard personalListSyncEnabled else { return }
        let supported = try workspace.read(requireDownloaded: true).filter { !$0.deleted && $0.apple == nil && $0.remote == nil }
        let folders = Set(supported.compactMap { item -> String? in
            if item.kind == .task { return item.folder }
            return item.groupType == "Folder" ? item.title : nil
        }).union([""])
        for folder in folders.subtracting(sharedLists.map(\.name)).sorted() {
            guard listAccount == account, self.workspace?.url == workspace.url, personalListSyncEnabled else { return }
            let response = try await ListService.call(account.server.appendingPathComponent("private-lists"), key: Vault.get(account.vaultKey), method: "POST", body: ["folder": folder])
            guard let id = response["id"] as? String, UUID(uuidString: id) != nil else { throw PlannerError.message("Could not sync this task list.") }
            let list = SharedList(url: account.server.appendingPathComponent("lists").appendingPathComponent(id), name: folder, owner: true, accountEmail: account.email)
            guard listAccount == account, self.workspace?.url == workspace.url else { return }
            try rememberList(list, select: false)
        }
    }

    func syncFocusHistory(_ account: ListAccount, workspace: Workspace) async throws {
        let key = "focus.exchange." + workspacePath + account.vaultKey
        guard defaults.bool(forKey: key + ".enabled") else { return }
        let credential = try Vault.get(account.vaultKey)
        let target = account.server.appendingPathComponent("history")
        let records = try workspace.read()
        let localToRemote = Dictionary(records.compactMap { item in item.sharedRevision.map { (item.id, $0.key) } }, uniquingKeysWith: { first, _ in first })
        let remoteToLocal = Dictionary(localToRemote.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        let local = focus.log.sessions ?? []
        var sent = min(local.count, defaults.integer(forKey: key + ".sent"))
        while sent < local.count && listAccount == account && self.workspace?.url == workspace.url {
            let end = min(sent + 50, local.count)
            let batch = local[sent..<end].map { original in
                var entry = original
                if let id = entry.taskID { entry.taskID = localToRemote[id] ?? id }
                return entry
            }
            let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(batch))
            _ = try await ListService.call(target, key: credential, method: "POST", body: ["sessions": data])
            sent = end; defaults.set(sent, forKey: key + ".sent")
        }
        var cursor = defaults.integer(forKey: key + ".cursor")
        while listAccount == account && self.workspace?.url == workspace.url {
            let page = try await ListService.call(target.appending(queryItems: [.init(name: "after", value: String(cursor))]), key: credential)
            let entries = try ListService.decoded(page["sessions"] ?? [], as: [RecordedSession].self)
            guard !entries.isEmpty, let next = page["cursor"] as? Int, next > cursor, listAccount == account else { break }
            focus.mergeHistory(entries.map { original in
                var entry = original
                if let id = entry.taskID { entry.taskID = remoteToLocal[id] ?? id }
                return entry
            })
            cursor = next; defaults.set(cursor, forKey: key + ".cursor")
            if entries.count < 100 { break }
        }
    }

    func key(for list: SharedList) throws -> String {
        if let email = list.accountEmail {
            guard let account = listAccount, account.email == email, account.ownsURL(list.url)
            else { throw PlannerError.message("Sign in to the list account for " + email + ".") }
            return try Vault.get(account.vaultKey)
        }
        return try Vault.get(list.credentialKey + (list.owner ? "" : " editor"))
    }
}

struct ListAccountSettings: View {
    @EnvironmentObject var planner: Planner
    @Binding var server: String
    @Binding var creationKey: String
    let invitation: String
    @State private var email = ""
    @State private var password = ""
    @State private var register = false
    @State private var status = ""
    @State private var working = false

    var body: some View {
        DisclosureGroup("Account & device sync") {
            VStack(alignment: .leading, spacing: 8) {
                if let account = planner.listAccount {
                    Text(account.email)
                    Text(account.server.absoluteString).font(.caption)
                    Toggle("Automatically sync new and existing local task lists", isOn: Binding(get: { planner.personalListSyncEnabled }, set: { enabled in
                        planner.personalListSyncEnabled = enabled
                        if enabled { Task { await planner.syncSharedLists() } }
                    }))
                    Toggle("Sync my focus history between devices", isOn: Binding(get: {
                        planner.defaults.bool(forKey: "focus.exchange." + planner.workspacePath + account.vaultKey + ".enabled")
                    }, set: { enabled in
                        planner.defaults.set(enabled, forKey: "focus.exchange." + planner.workspacePath + account.vaultKey + ".enabled")
                        planner.objectWillChange.send()
                        if enabled { Task { await planner.syncSharedLists() } }
                    }))
                    Text("Synced lists are private until you share them. Turning this off stops adding new lists.").font(.caption)
                    Button("Sign out on this Mac") { submit {
                        _ = try await ListService.call(account.server.appendingPathComponent("sessions"), key: Vault.get(account.vaultKey), method: "DELETE")
                        try Vault.set("", for: account.vaultKey); planner.listAccount = nil
                    } }
                } else {
                    Picker("Account", selection: $register) { Text("Sign in").tag(false); Text("Register").tag(true) }.pickerStyle(.segmented)
                    HStack {
                        TextField("Server URL", text: $server)
                        Button("This Mac") { submit {
                            let local = try await ListHost.shared.start(defaults: planner.defaults)
                            server = local.0; creationKey = local.1
                        } }
                    }
                    TextField("Email", text: $email)
                    SecureField("Password", text: $password)
                    if register && invitation.isEmpty { SecureField("Server creation key", text: $creationKey) }
                    Button(register ? "Create account" : "Sign in") { submit {
                        let base = try ListService.address(server)
                        let endpoint = base.appendingPathComponent(register ? "accounts" : "sessions")
                        var fields = ["email": email, "password": password]
                        if register, var invite = URLComponents(string: invitation), let secret = invite.fragment {
                            invite.fragment = nil
                            if let url = invite.url, ListAccount(server: base, email: email).ownsURL(url) {
                                fields["list"] = url.lastPathComponent; fields["invitation"] = secret
                            }
                        }
                        let result = try await ListService.call(endpoint, key: register ? creationKey : "", method: "POST", body: fields)
                        guard let token = result["token"] as? String, let email = result["email"] as? String else { throw PlannerError.message("Could not open account session.") }
                        let account = ListAccount(server: base, email: email)
                        try Vault.set(token, for: account.vaultKey); password = ""; planner.listAccount = account
                        await planner.syncSharedLists()
                    } }.disabled(server.isEmpty || email.isEmpty || password.isEmpty)
                }
                if !status.isEmpty { Text(status).font(.caption).textSelection(.enabled) }
            }.padding(.vertical, 6).disabled(working)
        }
    }

    private func submit(_ action: @escaping @MainActor () async throws -> Void) {
        working = true; status = ""
        Task { defer { working = false }; do { try await action() } catch { status = error.localizedDescription } }
    }
}
