import SwiftUI
import UniformTypeIdentifiers

struct ListLibrary: View {
    @EnvironmentObject var planner: Planner
    @State private var creating = false
    var body: some View {
        let tasks = planner.active.filter { $0.kind == .task && !$0.completed }
        let counts = Dictionary(grouping: tasks, by: \.folder).mapValues(\.count)
        VStack {
            if planner.folderNames.isEmpty {
                Spacer()
                Image(systemName: "square.grid.2x2").font(.largeTitle).foregroundStyle(muted)
                Text("Create your first list").font(.title2.bold())
                Button("Create a list") { creating = true }.buttonStyle(PlannerActionStyle(primary: true))
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170))], spacing: 12) {
                        ForEach(planner.folderNames, id: \.self) { name in
                            Button {
                                planner.boardList = name; planner.navigate(.plan)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ListGlyph(style: planner.listStyle(name)).frame(width: 30, height: 30)
                                    Text(name).lineLimit(1).font(.headline)
                                    Text("\(counts[name] ?? 0) open tasks").font(.caption).foregroundStyle(muted)
                                }.padding(14).frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                                    .background(soft, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                        Button { creating = true } label: {
                            Label("Create list", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 108)
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(muted.opacity(0.5), style: StrokeStyle(dash: [4])) }
                        }
                    }.buttonStyle(.plain).padding(2)
                }
            }
            Button("Open task board") { planner.boardList = nil; planner.navigate(.plan) }.buttonStyle(PlannerActionStyle())
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $creating) { ListAppearanceEditor() }
    }
}

struct ListGlyph: View {
    let style: [String:String]
    var body: some View {
        if let image = style["image"].flatMap({ Data(base64Encoded: $0) }).flatMap(NSImage.init(data:)) {
            Image(nsImage: image).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            Image(systemName: style["symbol"] ?? "list.bullet").foregroundStyle(ListAppearanceEditor.colors[style["color"] ?? "Mint"] ?? .mint)
        }
    }
}

extension Planner {
    func listStyle(_ name: String) -> [String:String] {
        diskListGroup(name)?.properties ?? [:]
    }
    private func diskListGroup(_ name: String) -> Item? {
        listGroups.first { $0.title == name }
    }
    func setListStyle(_ name: String, style: [String:String]) throws {
        guard let workspace else { throw PlannerError.message("Choose a workspace.") }
        let existing = diskListGroup(name)
        var group = existing ?? Item(kind: .note, title: name, groupType: "Folder")
        group.properties = style
        try workspace.write(group); reloadDisk()
        outboundHooks.enqueue(existing == nil ? .listCreated : .listUpdated, item: group, workspace: workspacePath)
    }
}

struct ListAppearanceEditor: View {
    static let colors: [String:Color] = ["Neutral": .primary, "Mint": .mint, "Blue": .blue, "Orange": .orange, "Pink": .pink, "Purple": .purple, "Yellow": .yellow]
    @EnvironmentObject var planner: Planner
    @Environment(\.dismiss) private var dismiss
    var original: String? = nil
    var finished: () -> Void = {}
    @State private var name = ""
    @State private var style = ["color": "Neutral", "symbol": "list.bullet"]
    @FocusState private var nameFocused: Bool
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PlannerSheetHeader(title: original == nil ? "Create list" : "List appearance", icon: "list.bullet", escapeCloses: true)
            HStack {
                ListGlyph(style: style).frame(width: 28, height: 28)
                TextField("List name", text: $name).focused($nameFocused).disabled(original != nil).onSubmit(save)
            }
            HStack {
                ForEach(Self.colors.keys.sorted(), id: \.self) { color in
                    Button { style["color"] = color } label: {
                        Circle().fill(Self.colors[color]!).frame(width: 25, height: 25)
                            .overlay { if style["color"] == color { Image(systemName: "checkmark").foregroundStyle(.black) } }
                    }.buttonStyle(.plain).accessibilityLabel(color)
                }
            }
            HStack {
                ForEach(["list.bullet", "briefcase", "house", "book", "figure.run", "star"], id: \.self) { symbol in
                    Button { style["symbol"] = symbol; style["image"] = nil } label: { Image(systemName: symbol) }
                        .accessibilityLabel(symbol)
                }
                Button("Image…") {
                    let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) {
                        let icon = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
                            image.draw(in: rect); return true
                        }
                        if let data = icon.tiffRepresentation { style["image"] = data.base64EncodedString() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("AI instructions").font(.callout.bold())
                TextField("Context for tasks in this list", text: Binding(get: { style["aiInstructions"] ?? "" },
                          set: { style["aiInstructions"] = String($0.prefix(800)) }), axis: .vertical).lineLimit(2...5)
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            HStack { Spacer(); Button(original == nil ? "Create list" : "Save", action: save).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction) }
        }.padding(16).frame(width: 400).modifier(PlannerSurface())
            .onAppear { if let original { name = original; style = planner.listStyle(original) } else { nameFocused = true } }
    }
    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { error = "Enter a list name."; return }
        guard original != nil || !planner.folderNames.contains(title) else { error = "A list with this name already exists."; return }
        do {
            try planner.setListStyle(title, style: style); planner.boardList = title; planner.navigate(.plan)
            dismiss(); finished()
        } catch { self.error = error.localizedDescription }
    }
}
