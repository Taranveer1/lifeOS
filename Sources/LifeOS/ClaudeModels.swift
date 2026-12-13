import CryptoKit
import SwiftUI

struct ClaudeModel: Identifiable, Decodable, Equatable {
    let id: String
    let displayName: String
    let lifecycle: String?
    enum CodingKeys: String, CodingKey { case id, displayName = "display_name", lifecycle }
}

enum ClaudeCredential {
    enum Source: String { case saved = "Saved in Keychain", environment = "From ANTHROPIC_API_KEY" }

    static func current(allowInteraction: Bool = true) throws -> (key: String, source: Source)? {
        if let key = try Vault.read(Provider.claude.rawValue, allowInteraction: allowInteraction) { return (key, .saved) }
        if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            return (key, .environment)
        }
        return nil
    }
}

actor ClaudeCatalog {
    static let shared = ClaudeCatalog()
    private var cache: (fingerprint: SHA256.Digest, date: Date, models: [ClaudeModel])?

    func models(key: String, refresh: Bool = false, session: URLSession = .shared) async throws -> [ClaudeModel] {
        let fingerprint = SHA256.hash(data: Data(key.utf8))
        if !refresh, let cache, cache.fingerprint == fingerprint, Date().timeIntervalSince(cache.date) < 300 { return cache.models }
        struct Page: Decodable {
            let data: [ClaudeModel]
            let has_more: Bool
            let last_id: String?
        }
        var models: [ClaudeModel] = []
        var ids = Set<String>()
        var cursors = Set<String>()
        var cursor: String?
        repeat {
            var url = URLComponents(string: "https://api.anthropic.com/v1/models")!
            url.queryItems = [URLQueryItem(name: "limit", value: "100")] + (cursor.map { [URLQueryItem(name: "after_id", value: $0)] } ?? [])
            var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                switch code {
                case 401: throw PlannerError.message("Anthropic rejected the API key. Enter a valid key to reconnect.")
                case 403: throw PlannerError.message("This key does not have permission to list models in its Anthropic workspace.")
                case 429: throw PlannerError.message("Anthropic’s rate limit was reached. Try refreshing in a moment.")
                default: throw PlannerError.message("Couldn’t load Claude models (HTTP \(code)). Try again.")
                }
            }
            let page = try JSONDecoder().decode(Page.self, from: data)
            models.append(contentsOf: page.data.filter { !$0.id.isEmpty && $0.lifecycle != "retired" && ids.insert($0.id).inserted })
            if page.has_more {
                guard let next = page.last_id, cursors.insert(next).inserted else {
                    throw PlannerError.message("Anthropic returned an incomplete model list. Try refreshing.")
                }
                cursor = next
            } else { cursor = nil }
        } while cursor != nil
        guard !models.isEmpty else { throw PlannerError.message("No Claude models are available for this API key.") }
        cache = (fingerprint, .now, models)
        return models
    }

    static func selection(saved: String?, available: [ClaudeModel]) -> ClaudeModel? {
        if let saved, let exact = available.first(where: { $0.id == saved }) { return exact }
        func normalize(_ name: String) -> String { name.lowercased().replacingOccurrences(of: "claude", with: "").filter { $0.isLetter || $0.isNumber } }
        if let saved, !saved.isEmpty, let match = available.first(where: { normalize($0.id) == normalize(saved) || normalize($0.displayName) == normalize(saved) }) { return match }
        return available.first
    }
}

@MainActor final class ClaudeConnection: ObservableObject {
    @Published private(set) var models: [ClaudeModel] = []
    @Published private(set) var source: ClaudeCredential.Source?
    @Published private(set) var loading = false
    @Published private(set) var issue: String?
    private var checkedAt: Date?

    func connect(defaults: UserDefaults, demo: Bool, enteredKey: String = "", force: Bool = false) async -> Bool {
        guard !demo, !loading else { return false }
        if !force, let checkedAt, Date().timeIntervalSince(checkedAt) < 300 { return !models.isEmpty }
        let replacement = enteredKey.trimmingCharacters(in: .whitespacesAndNewlines)
        loading = true
        issue = nil
        defer { loading = false }
        do {
            let key: String
            if replacement.isEmpty {
                let existing = try await Task.detached { try ClaudeCredential.current() }.value
                source = existing?.source
                guard let existing else { models = []; checkedAt = .now; return false }
                key = existing.key
            } else { key = replacement }
            let available = try await ClaudeCatalog.shared.models(key: key, refresh: force)
            try Task.checkCancellation()
            if !replacement.isEmpty {
                try Vault.set(replacement, for: Provider.claude.rawValue)
                source = .saved
            }
            let setting = "model." + Provider.claude.rawValue
            if let model = ClaudeCatalog.selection(saved: defaults.string(forKey: setting), available: available) { defaults.set(model.id, forKey: setting) }
            models = available
            checkedAt = .now
            return true
        } catch is CancellationError { return false }
        catch { issue = error.localizedDescription; return false }
    }
}

struct ClaudeSettings: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var connection: ClaudeConnection
    @AppStorage("model.Claude") private var model = ""
    @State private var key = ""
    @State private var replacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Anthropic API key", systemImage: "key").font(.headline)
                Spacer()
                if connection.source != nil && !replacing {
                    Button("Replace key") { replacing = true }.buttonStyle(.borderless)
                }
            }
            if let source = connection.source { Label(source.rawValue, systemImage: "lock.fill").font(.caption).foregroundStyle(muted) }
            if !planner.demo && (replacing || connection.source == nil) && !connection.loading {
                SecureField("Paste your Anthropic API key", text: $key).textFieldStyle(.roundedBorder)
                    .onSubmit { if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { connect() } }
                HStack {
                    Button("Connect Claude", action: connect).buttonStyle(PlannerActionStyle(primary: true)).disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if replacing { Button("Cancel") { key = ""; replacing = false } }
                }
            }
            if planner.demo { Text("Open your personal workspace to connect your Anthropic account.").font(.callout).foregroundStyle(muted) }
            if connection.loading { ProgressView("Loading account models…").controlSize(.small) }
            if !connection.models.isEmpty {
                Divider()
                LabeledContent("Model") {
                    Picker("Claude model", selection: $model) {
                        ForEach(connection.models) { entry in Text(entry.displayName).tag(entry.id) }
                    }.labelsHidden().accessibilityLabel("Claude model")
                }
                Text(model).font(.caption.monospaced()).foregroundStyle(muted).textSelection(.enabled)
            }
            if connection.source != nil && !connection.loading && !replacing {
                Button { Task { _ = await connection.connect(defaults: planner.defaults, demo: planner.demo, force: true) } }
                    label: { Label("Refresh models", systemImage: "arrow.clockwise") }.buttonStyle(.borderless)
            }
            if let issue = connection.issue { Text(issue).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
        }.padding(14).background(soft.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            .task { _ = await connection.connect(defaults: planner.defaults, demo: planner.demo) }
    }
    private func connect() {
        Task {
            if await connection.connect(defaults: planner.defaults, demo: planner.demo, enteredKey: key, force: true) {
                key = ""; replacing = false
            }
        }
    }
}
