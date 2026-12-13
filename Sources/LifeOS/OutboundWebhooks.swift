import SwiftUI
import CryptoKit

enum HookEvent: String, CaseIterable, Codable {
    case created = "task.created", updated = "task.updated", deleted = "task.deleted"
    case completed = "task.completed", reopened = "task.reopened"
    case listCreated = "list.created", listUpdated = "list.updated"
    var isList: Bool { rawValue.hasPrefix("list.") }
}

struct HookDestination: Identifiable, Codable {
    var id = UUID()
    let host: String
    let folder: String?
    let workspace: String
    let events: Set<HookEvent>
    var key: String { "outbound webhook " + id.uuidString }
}

struct HookPayload: Codable {
    var id = UUID()
    let event: HookEvent
    var timestamp = Date.now.ISO8601Format()
    let recordID: UUID
    let list: String
    let title: String
}

private struct HookDelivery: Codable, Identifiable {
    var id = UUID()
    let destination: UUID
    let payload: HookPayload
    var attempts = 0
    var nextAttempt = Date.distantPast
}

private struct HookCredentials: Codable { let url: URL; let secret: String }
private final class HookRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor final class OutboundWebhooks: ObservableObject {
    @Published private(set) var destinations: [HookDestination]
    @Published private var queue: [HookDelivery]
    private let defaults: UserDefaults
    private var sending = false
    private static let session = URLSession(configuration: .ephemeral, delegate: HookRedirectPolicy(), delegateQueue: nil)

    private let readSecret: (String, Bool) throws -> String
    private let writeSecret: (String, String) throws -> Void
    private let post: (URLRequest) async throws -> Int

    init(defaults: UserDefaults,
         readSecret: @escaping (String, Bool) throws -> String = { key, interactive in
             guard let value = try Vault.read(key, allowInteraction: interactive) else { throw PlannerError.message("The signing key is unavailable.") }
             return value
         },
         writeSecret: @escaping (String, String) throws -> Void = { value, key in try Vault.set(value, for: key) },
         post: ((URLRequest) async throws -> Int)? = nil) {
        self.readSecret = readSecret
        self.writeSecret = writeSecret
        self.post = post ?? { request in
            let (_, response) = try await OutboundWebhooks.session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        self.defaults = defaults
        destinations = defaults.data(forKey: "hooks.destinations").flatMap { try? JSONDecoder().decode([HookDestination].self, from: $0) } ?? []
        queue = defaults.data(forKey: "hooks.queue").flatMap { try? JSONDecoder().decode([HookDelivery].self, from: $0) } ?? []
    }

    func add(url: URL, folder: String?, workspace: String, events: Set<HookEvent>) throws {
        guard url.scheme?.lowercased() == "https", let host = url.host(), !host.isEmpty, url.user == nil, url.password == nil,
              url.fragment == nil, !events.isEmpty else { throw PlannerError.message("Enter an HTTPS endpoint and choose at least one event.") }
        let destination = HookDestination(host: host, folder: folder, workspace: workspace, events: events)
        let secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
        let data = try JSONEncoder().encode(HookCredentials(url: url, secret: secret))
        try writeSecret(String(decoding: data, as: UTF8.self), destination.key)
        destinations.append(destination)
        persist()
    }

    private func credentials(_ target: HookDestination, interactive: Bool = false) throws -> HookCredentials {
        try JSONDecoder().decode(HookCredentials.self, from: Data(readSecret(target.key, interactive).utf8))
    }

    func copySecret(_ destination: HookDestination) throws {
        let secret = try credentials(destination, interactive: true).secret
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(secret, forType: .string)
    }

    func remove(_ destination: HookDestination) throws {
        try writeSecret("", destination.key)
        destinations.removeAll { $0.id == destination.id }
        queue.removeAll { $0.destination == destination.id }
        persist()
    }

    func pending(_ target: HookDestination) -> Int { queue.filter { $0.destination == target.id }.count }

    func enqueue(_ event: HookEvent, item: Item, workspace: String) {
        guard event.isList || item.kind == .task else { return }
        let list = event.isList ? item.title : item.folder
        let targets = destinations.filter { $0.workspace == workspace && $0.events.contains(event) && ($0.folder == nil || $0.folder == list) }
        guard !targets.isEmpty else { return }
        let payload = HookPayload(event: event, recordID: item.id, list: list, title: item.title)
        queue += targets.map { HookDelivery(destination: $0.id, payload: payload) }
        persist()
        Task { await flush() }
    }

    static func request(url: URL, secret: String, payload: HookPayload) throws -> URLRequest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = try encoder.encode(payload)
        let signature = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: Data(secret.utf8)))
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.httpMethod = "POST"; request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(payload.id.uuidString, forHTTPHeaderField: "Idempotency-Key")
        request.setValue(signature.map { String(format: "%02x", $0) }.joined(), forHTTPHeaderField: "X-LifeOS-Signature")
        return request
    }

    func flush(now: Date = .now) async {
        guard !sending, !queue.isEmpty else { return }
        sending = true
        defer { sending = false }
        var seen = Set<UUID>()
        let ready = queue.filter { seen.insert($0.destination).inserted && $0.nextAttempt <= now }
        for delivery in ready {
            guard let target = destinations.first(where: { $0.id == delivery.destination }) else { continue }
            do {
                let entry = try credentials(target)
                let request = try Self.request(url: entry.url, secret: entry.secret, payload: delivery.payload)
                let status = try await post(request)
                guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
                queue.removeAll { $0.id == delivery.id }
            } catch {
                if let i = queue.firstIndex(where: { $0.id == delivery.id }) {
                    queue[i].attempts += 1
                    queue[i].nextAttempt = Date.now.addingTimeInterval(min(3600, 5 * pow(2, Double(min(queue[i].attempts, 10)))))
                }
            }
            persist()
        }
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(destinations), forKey: "hooks.destinations")
        defaults.set(try? JSONEncoder().encode(queue), forKey: "hooks.queue")
    }
}

struct OutboundWebhookSettings: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var hooks: OutboundWebhooks
    @State private var adding = false
    @State private var url = ""
    @State private var folder: String?
    @State private var scope = "Tasks"
    @State private var events = Set(HookEvent.allCases)
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Outbound webhooks").font(.headline); Spacer(); Button("Add destination") { adding = true } }
            ForEach(hooks.destinations.filter { $0.workspace == planner.workspacePath }) { destination in
                VStack(alignment: .leading) {
                    Text(destination.host).font(.headline)
                    Text((destination.folder ?? "All lists") + " · " + String(hooks.pending(destination)) + " pending").foregroundStyle(muted)
                    HStack {
                        Button("Copy signing secret") { do { try hooks.copySecret(destination) } catch { self.error = error.localizedDescription } }
                        Button("Remove destination") { do { try hooks.remove(destination) } catch { self.error = error.localizedDescription } }
                    }
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }.plannerCard().sheet(isPresented: $adding) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add destination").font(.title3.bold())
                TextField("Webhook URL", text: $url)
                Picker("Webhook scope", selection: $scope) { Text("Tasks").tag("Tasks"); Text("Lists").tag("Lists") }.pickerStyle(.segmented)
                Picker("List", selection: $folder) {
                    Text("All lists").tag(String?.none)
                    ForEach(planner.folderNames, id: \.self) { Text($0).tag(Optional($0)) }
                }
                ForEach(HookEvent.allCases.filter { $0.isList == (scope == "Lists") }, id: \.self) { event in
                    Toggle(event.rawValue, isOn: Binding(get: { events.contains(event) }, set: { value in
                        if value { events.insert(event) } else { events.remove(event) }
                    }))
                }
                Text("Sends the record ID, title, list, and event time for changes made on this Mac.").font(.caption).foregroundStyle(muted)
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
                HStack { Spacer(); Button("Cancel") { adding = false }.keyboardShortcut(.cancelAction)
                    Button("Create") {
                        do {
                            guard let target = URL(string: url) else { throw PlannerError.message("Enter an HTTPS endpoint.") }
                            try hooks.add(url: target, folder: folder, workspace: planner.workspacePath, events: events.filter { $0.isList == (scope == "Lists") })
                            adding = false
                        } catch { self.error = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 370).onAppear { url = ""; folder = nil; scope = "Tasks"; events = Set(HookEvent.allCases); error = "" }
        }
    }
}
