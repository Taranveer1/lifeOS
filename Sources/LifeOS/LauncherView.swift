import SwiftUI

struct LauncherView: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var highlighted = 0
    let initialKind: ItemKind
    var newList: () -> Void = {}

    private enum Result: Hashable {
        case scope(String), create(ItemKind, String), list(String), item(UUID), newList, reports, library
    }
    private struct Row {
        let action: Result
        let title: String
        let detail: String
        let icon: String
    }

    private var results: [Row] {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = input.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        let scope = parts.first.map(String.init)?.lowercased() ?? ""
        let filtered = ["/lists", "/tasks", "/done"].contains(scope)
        let term = filtered ? (parts.count > 1 ? String(parts[1]) : "") : input
        var rows: [Row] = []
        if scope.hasPrefix("/") && !filtered {
            return ["/lists", "/tasks", "/done"].filter { $0.hasPrefix(scope) }.map {
                Row(action: .scope($0), title: $0, detail: "Search scope", icon: "magnifyingglass")
            }
        }
        if input.isEmpty {
            rows = [Row(action: .create(.task, ""), title: "Add new task", detail: "", icon: "plus"),
                    Row(action: .newList, title: "Add new list", detail: "", icon: "folder.badge.plus"),
                    Row(action: .reports, title: "Go to Reports", detail: "", icon: "chart.bar")]
        }
        if !input.isEmpty && (!filtered || scope == "/lists") {
            if scope == "/lists" && term.isEmpty || input.lowercased() == "all lists" {
                rows.append(Row(action: .library, title: "Open list library", detail: "", icon: "square.grid.2x2"))
            }
            rows += planner.folderNames.filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) }.prefix(15).map {
                Row(action: .list($0), title: $0, detail: "List", icon: "list.bullet")
            }
        }
        if scope != "/lists" {
            let matches = planner.active.filter { item in
                if scope == "/done" && (item.kind != .task || !item.completed) { return false }
                if scope == "/tasks" && (item.kind != .task || item.completed) { return false }
                return term.isEmpty || planner.matches(item, term)
            }.sorted { $0.modified > $1.modified }
            rows += matches.prefix(input.isEmpty ? 5 : 35).map {
                Row(action: .item($0.id), title: $0.title, detail: $0.completed ? "Done" : $0.folder.isEmpty ? $0.kind.label : $0.folder, icon: $0.kind.symbol)
            }
        }
        if !input.isEmpty && !filtered {
            let words = input.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            let kind = words.count >= 2 && words[0].lowercased() == "new" ? ItemKind(rawValue: words[1].lowercased()) : nil
            let explicit = kind.map(ItemKind.supported.contains) == true
            let type = explicit ? kind! : initialKind
            let text = explicit ? (words.count == 3 ? String(words[2]) : "") : input
            let row = Row(action: .create(type, text), title: text.isEmpty ? "New " + type.rawValue : "Create “" + text + "”", detail: type.label, icon: "plus")
            if explicit { rows.insert(row, at: 0) } else { rows.append(row) }
        }
        return rows
    }

    var body: some View {
        let rows = results
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(muted)
                TextField("Search tasks, lists, or type /", text: $query).textFieldStyle(.plain).font(.title3)
                    .focused($focused).onSubmit { if rows.indices.contains(highlighted) { run(rows[highlighted].action) } }
                    .onKeyPress(.downArrow) { highlighted = min(max(0, rows.count - 1), highlighted + 1); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(0, highlighted - 1); return .handled }
                Button("Esc") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.plain).foregroundStyle(muted)
            }.padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(rows.enumerated()), id: \.element.action) { index, row in
                            if query.isEmpty && (index == 0 || index == 3) {
                                Text(index == 0 ? "Quick actions" : "Recent").font(.caption.bold()).foregroundStyle(muted).padding(6)
                            }
                            Button { run(row.action) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: row.icon).frame(width: 18).foregroundStyle(muted)
                                    Text(row.title).lineLimit(1)
                                    Spacer()
                                    Text(row.detail).font(.caption).foregroundStyle(muted)
                                }.padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
                                    .background(index == highlighted ? coral.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain).id(index)
                        }
                        if rows.isEmpty { Text("No matching results").foregroundStyle(muted).padding() }
                    }.padding(8)
                }.onChange(of: highlighted) { _, index in proxy.scrollTo(index) }
            }
            Divider()
            HStack {
                ForEach(["/lists", "/tasks", "/done"], id: \.self) { filter in
                    Button(filter) { query = filter + " "; focused = true }.buttonStyle(.plain)
                }
                Spacer(); Text("↑↓ Navigate    ↵ Open")
            }.font(.caption).foregroundStyle(muted).padding(12)
        }.modifier(PlannerSurface()).plannerSheetSize(width: 530, height: 395)
            .onAppear { focused = true }.onChange(of: query) { highlighted = 0 }
    }

    private func run(_ action: Result) {
        switch action {
        case let .scope(scope): query = scope + " "; focused = true
        case let .create(kind, text): planner.prepareCapture(kind, input: text)
        case let .list(name): planner.boardList = name; planner.navigate(.plan); dismiss()
        case let .item(id): planner.select(id); dismiss()
        case .library: planner.navigate(.lists); dismiss()
        case .reports: planner.navigate(.analytics); dismiss()
        case .newList: newList(); dismiss()
        }
    }
}
