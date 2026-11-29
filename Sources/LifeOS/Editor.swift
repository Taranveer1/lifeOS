import SwiftUI
import AppKit

extension View {
    @MainActor func plannerSheetSize(width: CGFloat, height: CGFloat) -> some View {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame.size ?? CGSize(width: width + 40, height: height + 70)
        return frame(width: min(width, visible.width - 40), height: min(height, visible.height - 70))
    }
}

struct PlannerEditorSheet<Fields: View, Actions: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let fields: Fields
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlannerSheetHeader(title: title, icon: icon)
            ScrollView {
                VStack(alignment: .leading, spacing: 13) { fields }
                    .plannerCard(padding: 16).padding(14)
            }
            .background(soft.opacity(0.65))
            Divider()
            HStack(spacing: 8) { actions }.buttonStyle(PlannerActionStyle()).padding(.horizontal, 18).padding(.vertical, 12)
        }.modifier(PlannerSurface())
    }
}

struct EditItemView: View {
    @EnvironmentObject var planner: Planner
    @Environment(\.dismiss) var dismiss
    let editor: Editor
    @State var item: Item
    @State private var tags: String
    @State private var destination = ""
    @State private var subtask = ""
    @State private var column = ""
    @State private var files: [URL] = []
    @State private var error: String?
    @State private var detailsOpen = false
    @FocusState private var titleFocus: Bool
    init(editor: Editor) {
        self.editor = editor; _item = State(initialValue: editor.item)
        _tags = State(initialValue: editor.item.tags.joined(separator: ", "))
    }
    var body: some View {
        Group {
            if item.kind == .event {
                EventEditor(item: $item, destination: $destination, editing: editor.original != nil, error: error, save: commit) {
                    organizationFields
                    linkedFields
                }
            } else if item.kind == .task {
                TaskEditor(item: $item, destination: $destination, editing: editor.original != nil, error: error, save: commit) {
                    organizationFields
                    subtaskFields
                    linkedFields
                }
            } else { standardEditor }
        }.onAppear {
            destination = item.apple?.calendarID ?? (editor.original == nil && item.remote == nil ? planner.destination(for: item.kind) : nil) ?? ""
            if item.kind != .event && item.kind != .task { titleFocus = true }
        }
    }
    private var standardEditor: some View {
        PlannerEditorSheet(title: "\(editor.original == nil ? "New" : "Edit") \(item.kind.rawValue)", icon: item.kind.symbol) {
            TextField(item.kind.label + " name", text: $item.title).textFieldStyle(.plain).font(.system(size: 24, weight: .semibold)).focused($titleFocus)
            if item.kind == .habit {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Repeat").font(.caption.weight(.semibold)).foregroundStyle(muted)
                    HStack(spacing: 4) {
                        ForEach(RepeatRule.allCases.filter { $0 != .none }, id: \.self) { rule in
                            Button { item.repeatRule = rule } label: {
                                Text(rule.rawValue.capitalized).font(.callout.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .foregroundStyle(item.repeatRule == rule ? ink : muted)
                                    .background(item.repeatRule == rule ? coral.opacity(0.15) : soft, in: Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(item.repeatRule == rule ? .isSelected : [])
                        }
                    }
                }
            }
            if item.kind != .note || item.date != nil {
                if item.date != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack { scheduleFields }
                        VStack(alignment: .leading, spacing: 8) { scheduleFields }
                    }
                    if item.kind == .habit {
                        Picker("Alert", selection: $item.notificationMinutes) {
                            Text("None").tag(Int?.none)
                            ForEach(Array(Set([0,5,10,15,30,60,1440] + [item.notificationMinutes].compactMap { $0 })).sorted(), id: \.self) { minute in
                                Text(minute == 0 ? "At time of item" : "\(minute) minutes before").tag(Optional(minute))
                            }
                        }
                    }
                    if item.kind != .habit && !destination.isEmpty {
                        Picker("Repeat", selection: $item.repeatRule) {
                            ForEach(RepeatRule.allCases.filter { item.kind != .habit || $0 != .none }, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                    }
                }
            }
            Divider()
            if item.kind == .note {
                Text("Note").font(.headline)
                BlockEditor(text: $item.body, links: $item.links, owner: item.id)
            } else {
                TextField("Add notes…", text: $item.body, axis: .vertical).textFieldStyle(.plain).lineLimit(2...8)
                    .padding(11).background(soft.opacity(0.7), in: RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Notes")
            }
            DisclosureGroup("More options", isExpanded: $detailsOpen) {
                VStack(alignment: .leading, spacing: 12) {
                    organizationFields
                    linkedFields
                }.padding(.vertical, 9)
            }
            if let error { Text(error).foregroundStyle(.red) }
        } actions: {
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(editor.original == nil ? "Create " + item.kind.rawValue : "Save", action: commit).buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction).accessibilityIdentifier("editor-save").disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || item.readOnly)
        }.plannerSheetSize(width: 510, height: item.kind == .note ? 610 : 525)
    }
    @ViewBuilder private var scheduleFields: some View {
        DatePicker(item.kind == .habit ? "Starts" : "Date", selection: start, displayedComponents: item.allDay ? [.date] : [.date,.hourAndMinute])
        Toggle("All day", isOn: $item.allDay).toggleStyle(.switch).controlSize(.small)
    }
    @ViewBuilder private var organizationFields: some View {
        HStack { TextField("Folder", text: $item.folder); TextField("Tags, separated by commas", text: $tags) }
        if item.kind == .collection {
            Text("Collection properties").font(.headline)
            ForEach(item.columns ?? [], id: \.self) { Text($0) }
            HStack { TextField("New property name", text: $column); Button("Add property") {
                if !(item.columns ?? []).contains(column) { item.columns = (item.columns ?? []) + [column] }; column = ""
            }.disabled(column.isEmpty) }
        } else {
            Picker("Collection", selection: $item.collectionID) {
                Text("None").tag(UUID?.none)
                ForEach(planner.active.filter { $0.kind == .collection }) { Text($0.title).tag(Optional($0.id)) }
            }
            if let collection = planner.active.first(where: { $0.id == item.collectionID }) {
                ForEach(collection.columns ?? [], id: \.self) { field in
                    TextField(field, text: Binding(get: { item.properties?[field] ?? "" }, set: { value in
                        var props = item.properties ?? [:]; props[field] = value; item.properties = props
                    }))
                }
            }
        }
        Toggle("Favorite", isOn: $item.starred)
    }
    @ViewBuilder private var subtaskFields: some View {
        ForEach($item.subtasks) { $sub in
            HStack {
                Toggle("Complete subtask", isOn: $sub.done).labelsHidden()
                TextField("Subtask", text: $sub.title)
                Button { item.subtasks.removeAll { $0.id == sub.id } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).accessibilityLabel("Remove subtask")
            }
        }
        HStack {
            TextField("New subtask", text: $subtask).onSubmit(addSubtask)
            Button("Add", action: addSubtask).disabled(subtask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
    private func addSubtask() {
        let title = subtask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        item.subtasks.append(Subtask(title: title)); subtask = ""
    }
    @ViewBuilder private var linkedFields: some View {
        Menu("Link an item") {
            ForEach(planner.active.filter { $0.id != item.id }) { other in
                Button { if item.links.contains(other.id) { item.links.removeAll { $0 == other.id } } else { item.links.append(other.id) } }
                label: { Label(other.title, systemImage: item.links.contains(other.id) ? "checkmark" : other.kind.symbol) }
            }
        }
        ForEach(planner.active.filter { item.links.contains($0.id) }) { linked in Label(linked.title, systemImage: "link").font(.caption) }
        Button("Attach files…") {
            let panel = NSOpenPanel(); panel.allowsMultipleSelection = true
            if panel.runModal() == .OK { files += panel.urls }
        }
        ForEach(files, id: \.self) { Text($0.lastPathComponent).font(.caption) }
        if item.kind == .event || item.kind == .task {
            ForEach(item.attachments) { file in Label(file.name, systemImage: "paperclip").font(.caption) }
        }
    }
    private var start: Binding<Date> {
        Binding(get: { item.date ?? .now }, set: { date in
            if let old = item.date, let end = item.end { item.end = date.addingTimeInterval(end.timeIntervalSince(old)) }
            item.date = date
        })
    }
    private func commit() {
        item.tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        do {
            if let folder = planner.workspace?.assets {
                while let file = files.first {
                    let attachment = Attachment(name: file.lastPathComponent)
                    try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(attachment.filename))
                    item.attachments.append(attachment); files.removeFirst()
                }
            }
            if planner.save(item, original: editor.original, destination: destination.isEmpty ? nil : destination) { dismiss() }
            else { error = planner.message; planner.message = nil }
        } catch { self.error = error.localizedDescription }
    }
}
struct NoteBlocks: View {
    @EnvironmentObject var planner: Planner
    let item: Item
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(item.body.components(separatedBy: "\n").enumerated()), id: \.offset) { index,line in
                if line.hasPrefix("[["), line.hasSuffix("]]"), let id = UUID(uuidString:String(line.dropFirst(2).dropLast(2))), let linked = planner.active.first(where: { $0.id == id }) {
                    Button { planner.select(id) } label: { Label(linked.title,systemImage:linked.kind.symbol) }.buttonStyle(.link)
                } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") {
                    let checked = line.hasPrefix("- [x] ")
                    Button {
                        var lines = item.body.components(separatedBy:"\n")
                        lines[index] = (checked ? "- [ ] " : "- [x] ") + String(line.dropFirst(6))
                        var edit = item; edit.body = lines.joined(separator:"\n")
                        _ = planner.save(edit,original:item,destination:item.apple?.calendarID)
                    } label: { Label(String(line.dropFirst(6)),systemImage:checked ? "checkmark.square.fill" : "square") }.buttonStyle(.plain).disabled(item.readOnly)
                } else if line.hasPrefix("# ") { Text(String(line.dropFirst(2))).font(.title2.bold()) }
                else if line.hasPrefix("## ") { Text(String(line.dropFirst(3))).font(.headline) }
                else if line.hasPrefix("- ") { Text("• " + line.dropFirst(2)) }
                else { Text((try? AttributedString(markdown: line)) ?? AttributedString(line)) }
            }
        }.textSelection(.enabled)
    }
}
struct BlockEditor: View {
    @EnvironmentObject var planner: Planner
    @Binding var text: String
    @Binding var links: [UUID]
    var owner: UUID
    @State private var blocks: [Block] = []
    @FocusState private var focused: UUID?
    @State private var writing: NoteWritingRequest?
    private struct Block: Identifiable, Equatable {
        var id = UUID()
        var value: String
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach($blocks) { $block in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Menu {
                        ForEach(["Text","Heading","Subheading","Bullet","Checklist","Quote","Code"],id: \.self) { kind in
                            Button(kind) { block.value = prefix(kind) + plain(block.value) }
                        }
                        Divider()
                        Button("Rewrite line…") { writing = NoteWritingRequest(blockID: block.id, source: block.value) }
                            .disabled(block.value.trimmingCharacters(in: .whitespaces).isEmpty || block.value.hasPrefix("[["))
                        Button("Move up") { move(block.id,by:-1) }
                        Button("Move down") { move(block.id,by:1) }
                        Button("Delete block",role:.destructive) { blocks.removeAll { $0.id == block.id }; if blocks.isEmpty { blocks = [Block(value:"")] } }
                    } label: { Image(systemName:"circle.grid.2x3.fill").foregroundStyle(.secondary) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    TextField("Write a block, or type /",text:$block.value,axis:.vertical)
                        .textFieldStyle(.plain).lineLimit(1...20)
                        .font(block.value.hasPrefix("# ") ? .title2.bold() : block.value.hasPrefix("## ") ? .headline : .body)
                        .focused($focused,equals:block.id)
                        .onKeyPress(.return) {
                            guard let i = blocks.firstIndex(where: { $0.id == block.id }) else { return .ignored }
                            let next = Block(value:""); blocks.insert(next,at:i+1); focused = next.id; return .handled
                        }
                    if !block.value.trimmingCharacters(in: .whitespaces).isEmpty && !block.value.hasPrefix("[[") {
                        Button { writing = NoteWritingRequest(blockID: block.id, source: block.value) } label: { Image(systemName: "sparkles") }
                            .buttonStyle(.plain).foregroundStyle(muted).help("Rewrite line").accessibilityLabel("Rewrite line").accessibilityIdentifier("note-rewrite-line")
                    }
                }.padding(.vertical,4)
                if block.value == "/" {
                    HStack {
                        ForEach(["Heading","Bullet","Checklist","Quote"],id: \.self) { kind in Button(kind) { block.value = prefix(kind) }.controlSize(.small) }
                    }
                }
            }
            HStack {
                Button { let b = Block(value:""); blocks.append(b); focused = b.id } label: { Label("Block",systemImage:"plus") }
                Button { writing = NoteWritingRequest(blockID: nil, source: text) } label: { Label("Summarize", systemImage: "sparkles") }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("note-summarize")
                Menu("Mention item") {
                    ForEach(planner.active.filter { $0.id != owner }) { target in
                        Button(target.title) {
                            let b = Block(value:"[[" + target.id.uuidString + "]]"); blocks.append(b)
                            if !links.contains(target.id) { links.append(target.id) }
                        }
                    }
                }.fixedSize()
            }.controlSize(.small)
        }.padding(9).background(soft,in:RoundedRectangle(cornerRadius:8))
        .sheet(item: $writing) { request in
            NoteWritingView(request: request, apply: { suggestion in
                if let id = request.blockID {
                    guard let index = blocks.firstIndex(where: { $0.id == id }), blocks[index].value == request.source else { return false }
                    blocks[index].value = suggestion
                } else {
                    guard text == request.source else { return false }
                    blocks.append(Block(value: "## Summary"))
                    blocks += suggestion.components(separatedBy: .newlines).map { Block(value: $0) }
                }
                return true
            })
        }
        .onAppear { blocks = text.components(separatedBy:"\n").map { Block(value:$0) } }
        .onChange(of:blocks) { _,next in text = next.map(\.value).joined(separator:"\n") }
    }
    private func move(_ id:UUID,by offset:Int) {
        guard let i = blocks.firstIndex(where: { $0.id == id }), blocks.indices.contains(i+offset) else { return }
        blocks.swapAt(i,i+offset)
    }
    private func prefix(_ kind:String) -> String {
        ["Heading":"# ", "Subheading":"## ", "Bullet":"- ", "Checklist":"- [ ] ", "Quote":"> ", "Code":"    "][kind] ?? ""
    }
    private func plain(_ value:String) -> String {
        for prefix in ["- [ ] ","- [x] ","## ","# ","- ","> ","    "] where value.hasPrefix(prefix) { return String(value.dropFirst(prefix.count)) }
        return value
    }
}
