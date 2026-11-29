import SwiftUI
import AppKit

func tagColor(_ name: String) -> Color {
    switch name.lowercased() { case "work": return .blue; case "health": return .green; case "ideas": return .purple; default: break }
    let choices: [Color] = [.blue, .green, .purple, .orange, .teal]
    return choices[name.utf8.reduce(0) { ($0 + Int($1)) % choices.count }]
}
extension ItemKind {
    var tint: Color {
        switch self {
        case .event: coral
        case .task: .blue
        case .habit: .teal
        case .note: .purple
        case .collection: .indigo
        }
    }
}

struct TagPill: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(tagColor(text)).background(tagColor(text).opacity(0.13), in: Capsule())
    }
}
struct ItemRow: View {
    @EnvironmentObject var planner: Planner
    var item: Item
    var compact = false
    var occurrence: Date?
    @State private var hovered = false
    @State private var confirmDelete = false
    var body: some View {
        let done = item.isDone(on: occurrence ?? planner.day)
        HStack(alignment: .top, spacing: 4) {
            if item.kind == .task || item.kind == .habit {
                Button { planner.toggle(item, on: occurrence, selectSaved: false) } label: {
                    ZStack {
                        let box = RoundedRectangle(cornerRadius: 5)
                        box.strokeBorder(done ? ink : item.priority > 0 ? Color.orange : .gray.opacity(0.52), lineWidth: 1.5)
                        if done {
                            box.fill(ink)
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(paper)
                        } else if item.kind == .habit {
                            Image(systemName: "flame").font(.system(size: 10)).foregroundStyle(muted)
                        }
                    }
                    .frame(width: 18, height: 18)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(item.readOnly || item.deleted)
                .accessibilityLabel((done ? "Reopen " : "Complete ") + item.title)
                .accessibilityValue(done ? "Completed" : "Open")
                .accessibilityIdentifier("item-row-completion-" + item.id.uuidString)
            }
            details(done: done)
            if (planner.page == .tasks || planner.page == .inbox) && !compact && item.kind == .task && !item.completed && !item.deleted && !item.isOnAgenda(on: .now) {
                Button { planner.planForToday(item) } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Plan for today", systemImage: "sun.max").fixedSize()
                        Image(systemName: "sun.max")
                    }.font(.caption).foregroundStyle(muted)
                        .padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Plan for today").accessibilityLabel("Plan " + item.title + " for today")
            }
            if !compact, !item.deleted, item.kind == .note, planner.page == .notes, !item.readOnly {
                Button("Continue writing") { planner.edit(item) }.buttonStyle(.link).font(.caption)
            }
            if !compact, planner.page == .collections, item.kind == .collection {
                Button("Open collection") { planner.navigate(.collection(item.id)) }.buttonStyle(.link).font(.caption)
            }
            if !compact, planner.page == .inbox, item.kind == .task && !item.completed {
                Button("Find time…") { planner.findTime(for: item) }.buttonStyle(.link).font(.caption)
            }
            if item.kind == .task && !item.completed && !item.deleted && hovered && !taskCard {
                FocusButton(timer: planner.focus, task: item, compact: true).buttonStyle(.plain).foregroundStyle(muted).padding(.vertical, 4)
            }
        }.onHover { hovered = $0 }.padding(.vertical, taskCard || libraryCard ? 5 : 2).padding(.horizontal, taskCard || libraryCard ? 7 : 3)
            .background(taskCard || libraryCard ? soft.opacity(hovered ? 0.85 : 0.5) : planner.selection == item.id ? .gray.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if (taskCard || libraryCard) && planner.selection == item.id { RoundedRectangle(cornerRadius: 9).strokeBorder(ink.opacity(0.62), lineWidth: 1).allowsHitTesting(false) }
            }
            .contextMenu {
                if item.deleted { Button("Restore") { planner.remove(item) } }
                else {
                    if item.kind == .task && !item.completed {
                        Button("Find time…") { planner.findTime(for: item) }
                        FocusButton(timer: planner.focus, task: item)
                        TopBarPinButton(item: item)
                        if !item.isOnAgenda(on: .now) {
                            Button("Plan for today") { planner.planForToday(item) }
                        } else if item.plannedDay == Item.dayKey(.now) && !item.happens(on: .now) {
                            Button("Remove from today’s plan") { planner.removeFromToday(item) }
                        }
                    }
                    Button("Open details") { planner.select(item.id) }
                    Button("Edit…") { planner.edit(item) }.disabled(item.readOnly)
                    Button(item.starred ? "Remove from favorites" : "Add to favorites") {
                        var next = item; next.starred.toggle(); _ = planner.save(next, original: item, destination: item.apple?.calendarID)
                    }.disabled(item.readOnly)
                    Divider()
                    Button("Move to Trash…", role: .destructive) { confirmDelete = true }.disabled(item.readOnly)
                }
            }.confirmationDialog("Move “\(item.title)” to Trash?", isPresented: $confirmDelete) {
                Button("Move to Trash", role: .destructive) { planner.remove(item) }
            } message: { Text(item.apple == nil ? "You can restore it from Trash." : "This also removes it from its Apple calendar or reminder list.") }
    }
    private func details(done: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if item.kind != .task && item.kind != .habit {
                Image(systemName: item.kind.symbol)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(item.kind.tint)
                    .frame(width: libraryCard ? 30 : 18, height: libraryCard ? 30 : 18)
                    .background(libraryCard ? item.kind.tint.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: compact ? 13 : 14, weight: .medium)).lineLimit(occurrence == nil ? 1 : 2)
                    .strikethrough(done).foregroundStyle(done ? .gray : ink)
                if libraryCard, item.kind == .note,
                   let preview = item.body.split(whereSeparator: \.isNewline).first {
                    let excerpt = String(preview.prefix(180))
                    Text((try? AttributedString(markdown: excerpt)) ?? AttributedString(excerpt)).font(.callout).foregroundStyle(muted).lineLimit(1)
                }
                if taskCard {
                    TaskCardMetadata(item: item)
                } else {
                    HStack(spacing: 5) {
                        if let occurrence, item.kind == .task, !item.happens(on: occurrence) {
                            Label("Planned", systemImage: "sun.max").foregroundStyle(muted)
                        } else if let date = item.date {
                            if item.kind == .task && planner.page == .today && !Calendar.current.isDate(date, inSameDayAs: planner.day) {
                                Text("Due " + date.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(muted)
                            }
                            else if occurrence == nil && (planner.page != .today || compact) { Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())).foregroundStyle(muted) }
                            if let occurrence, item.kind == .event && (item.allDay || date < Calendar.current.startOfDay(for: occurrence)) {
                                Text(item.allDay ? "All day" : "Continues").foregroundStyle(muted)
                            } else if !item.allDay { Text(date.formatted(date: .omitted, time: .shortened)).foregroundStyle(muted) }
                        }
                        if item.kind == .habit {
                            let stats = item.habitStats(asOf: occurrence ?? planner.day)
                            if libraryCard { Text((item.repeatRule == .none ? RepeatRule.daily : item.repeatRule).rawValue.capitalized).foregroundStyle(muted) }
                            Label("\(stats.streak)", systemImage: "flame")
                                .foregroundStyle(item.kind.tint).help("\(stats.streak) in a row")
                            Text("\(stats.monthRate)% this month").foregroundStyle(muted)
                        }
                        if !item.folder.isEmpty { TagPill(text: item.folder) }
                        if let first = item.tags.first, first != item.folder { TagPill(text: first) }
                        if item.readOnly { Image(systemName: "lock").foregroundStyle(muted) }
                    }.font(.system(size: 11)).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if !item.deleted && !item.readOnly {
                if item.kind == .collection { planner.navigate(.collection(item.id)) }
                else { planner.edit(item) }
            }
        }
        .onTapGesture { planner.select(item.id) }
        .onDrag { planner.dragProvider(item) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Open details")
        .accessibilityIdentifier("item-row-details-" + item.id.uuidString)
        .accessibilityAction { planner.select(item.id) }
    }

    private var libraryCard: Bool {
        !compact && occurrence == nil && planner.layout == .list && ![.today, .tasks, .upcoming].contains(planner.page)
    }

    private var taskCard: Bool { !compact && planner.page == .tasks && planner.layout == .list && item.kind == .task }
}

private struct TaskCardMetadata: View {
    let item: Item
    var body: some View {
        HStack(spacing: 5) {
            if let date = item.date {
                let overdue = !item.completed && date < Calendar.current.startOfDay(for: .now)
                let value = date.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened)
                pill(value, color: overdue ? coral : muted).help("Due " + value)
            }
            if item.priority > 0 {
                let high = item.priority < 5
                pill(high ? "High" : item.priority == 5 ? "Medium" : "Low", color: high ? coral : .orange)
            }
            if item.state != .open && !item.completed { pill(item.state.rawValue, color: item.state == .waiting ? .purple : .blue) }
            if item.plannedDay == Item.dayKey(.now) && !item.happens(on: .now) && !item.completed {
                pill("Planned today", color: coral)
            }
            if let primaryTag = item.tags.first { TagPill(text: primaryTag) }
            else if !item.folder.isEmpty { TagPill(text: item.folder) }
            if item.readOnly { Image(systemName: "lock").foregroundStyle(muted) }
        }.lineLimit(1)
    }

    private func pill(_ title: String, color: Color) -> some View {
        Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2).background(color.opacity(0.1), in: Capsule())
    }
}
struct RailView: View {
    @EnvironmentObject var planner: Planner
    @State private var filter: ItemKind?
    @State private var groupByDate = true
    @State private var draft = ""
    var body: some View {
        if planner.rail == .details, let selected = planner.selected { DetailView(item: selected).id(selected.id) }
        else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("Inbox").font(.system(size: 20, weight: .bold)).tracking(-0.6)
                    Spacer()
                    Menu(filter?.label ?? "All") {
                        Button("All") { filter = nil }
                        ForEach(ItemKind.allCases) { kind in Button(kind.label) { filter = kind } }
                    }.fixedSize().menuStyle(.borderlessButton)
                    ToolButton(icon: "line.3.horizontal.decrease", hint: "Toggle grouping") { groupByDate.toggle() }
                    ToolButton(icon: "sidebar.right", hint: "Hide Inbox") { planner.showRail = false }
                }.padding(.bottom, 13)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).stroke(.gray.opacity(0.4), lineWidth: 1.5).frame(width: 18, height: 18)
                    TextField("New task", text: $draft).textFieldStyle(.plain).onSubmit {
                        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        do { _ = try planner.addInboxTask(draft); draft = "" }
                        catch { planner.message = error.localizedDescription }
                    }
                }.padding(.bottom, 14)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        let values = planner.active.filter { !$0.completed && (filter == nil || $0.kind == filter) }
                        if groupByDate {
                            let start = Calendar.current.startOfDay(for: planner.day)
                            section("Overdue", values.filter { $0.kind == .task && !planner.isInInbox($0) && ($0.date ?? .distantFuture) < start })
                            section("Inbox", values.filter(planner.isInInbox))
                            section("Today", values.filter { !planner.isInInbox($0) && $0.isOnAgenda(on: planner.day) && !($0.kind == .task && ($0.date ?? .distantFuture) < start) })
                        } else { section("All", values) }
                    }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 17).padding(.top, 22)
        }
    }
    @ViewBuilder private func section(_ title: String, _ values: [Item]) -> some View {
        if !values.isEmpty {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(muted).padding(.top, 10).padding(.bottom, 2)
            ForEach(values) { ItemRow(item: $0, compact: true).padding(.horizontal, -6) }
        }
    }
}
struct DetailView: View {
    @EnvironmentObject var planner: Planner
    var item: Item
    var body: some View {
        if item.kind == .task { TaskInspector(item: item) }
        else { otherDetails }
    }
    private var otherDetails: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Label(item.kind.label, systemImage: item.kind.symbol).font(.caption.weight(.semibold))
                        .foregroundStyle(item.kind.tint).padding(.horizontal, 9).padding(.vertical, 5)
                        .background(item.kind.tint.opacity(0.1), in: Capsule())
                    Spacer()
                    if !item.readOnly && !item.deleted {
                        ToolButton(icon: "pencil", hint: "Edit " + item.kind.rawValue) { planner.edit(item) }.keyboardShortcut("e", modifiers: .command)
                    }
                    ToolButton(icon: "xmark", hint: "Close details") { planner.closeDetails() }
                }
                Text(item.title).font(.system(size: 23, weight: .bold)).textSelection(.enabled)
                if let date = item.date { Label(date.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened), systemImage: "calendar") }
                if let link = item.meetingURL, ["https","http"].contains(link.scheme) { Link("Join meeting",destination:link) }
                if let source = item.sourceName { Label(source, systemImage: item.readOnly ? "lock" : "arrow.triangle.2.circlepath") }
                if !item.folder.isEmpty { Label(item.folder, systemImage: "folder") }
                if !item.tags.isEmpty { ScrollView(.horizontal) { HStack { ForEach(item.tags, id: \.self) { TagPill(text: $0) } } } }
                if item.kind == .collection { Button("Open collection") { planner.navigate(.collection(item.id)) } }
                if let fields = item.properties { ForEach(fields.keys.sorted(),id: \.self) { key in LabeledContent(key,value:fields[key] ?? "") } }
                if item.kind == .habit {
                    let stats = item.habitStats(asOf:planner.day)
                    VStack(alignment: .leading, spacing: 8) {
                        Label((item.repeatRule == .none ? RepeatRule.daily : item.repeatRule).rawValue.capitalized, systemImage: "repeat")
                            .font(.callout.weight(.semibold))
                        Text("\(stats.streak) in a row · \(stats.monthRate)% this month").font(.caption).foregroundStyle(muted)
                        ProgressView(value: Double(stats.monthRate), total: 100).tint(item.kind.tint)
                    }.plannerCard()
                }
                if !item.body.isEmpty {
                    Divider()
                    if item.kind == .note { NoteBlocks(item: item) }
                    else { Text(item.body).textSelection(.enabled) }
                }
                ForEach(item.subtasks) { sub in
                    Button {
                        var next = item
                        if let i = next.subtasks.firstIndex(where: { $0.id == sub.id }) { next.subtasks[i].done.toggle() }
                        _ = planner.save(next, original: item, destination: item.apple?.calendarID)
                    } label: { Label(sub.title, systemImage: sub.done ? "checkmark.square.fill" : "square") }
                    .buttonStyle(.plain).disabled(item.readOnly)
                }
                ForEach(planner.active.filter { item.links.contains($0.id) || $0.links.contains(item.id) }) { linked in
                    Button { planner.select(linked.id) } label: { Label(linked.title, systemImage: "link") }.buttonStyle(.link)
                }
                ForEach(item.attachments) { file in
                    Button { if let url = planner.workspace?.assets.appendingPathComponent(file.filename) { NSWorkspace.shared.open(url) } }
                    label: { Label(file.name, systemImage: "paperclip") }.buttonStyle(.link)
                }
                if item.kind == .note { Button("Export Markdown…") { planner.exportNote(item) } }
                if item.deleted { Button("Restore item") { planner.remove(item) } }

            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }
}
struct BoardView: View {
    @EnvironmentObject var planner: Planner
    @State private var dropColumn: String?
    private let columns = ["Open", "In progress", "Waiting", "Done"]
    var body: some View {
        GeometryReader { area in
            let width = min(296, max(194, (area.size.width - 66) / 4))
            let groups = Dictionary(grouping: planner.visible) { $0.completed ? "Done" : $0.state.rawValue }
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(columns, id: \.self) { name in
                        let cards = groups[name] ?? []
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 7) {
                                Circle().fill(columnColor(name)).frame(width: 7, height: 7)
                                Text(name).font(.callout.weight(.semibold))
                                Spacer()
                                Text("\(cards.count)").font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(muted)
                            }.padding(.horizontal, 3).padding(.vertical, 4)
                            ForEach(cards) { item in
                                if item.kind == .task { TaskBoardCard(item: item) }
                                else { ItemRow(item: item).background(paper, in: RoundedRectangle(cornerRadius: 10)) }
                            }
                            if cards.isEmpty {
                                Text("Drop a task here").font(.caption).foregroundStyle(muted)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(muted.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4,4])) }
                            }
                        }.padding(10).frame(width: width, alignment: .topLeading)
                        .background(soft.opacity(0.68), in: RoundedRectangle(cornerRadius: 13))
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(dropColumn == name ? coral : .clear, lineWidth: 1.5) }
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first, let item = planner.active.first(where: { $0.id.uuidString == id && $0.kind == .task && !$0.readOnly }) else { return false }
                            var next = item
                            next.completed = name == "Done"; next.state = TaskState(rawValue: name) ?? .open
                            return planner.save(next, original: item, destination: item.apple?.calendarID)
                        } isTargeted: { over in
                            if over { dropColumn = name } else if dropColumn == name { dropColumn = nil }
                        }
                    }
                }.padding(15).frame(minWidth: area.size.width, alignment: .topLeading)
            }
        }
    }
    private func columnColor(_ name: String) -> Color {
        switch name {
        case "In progress": .blue
        case "Waiting": .orange
        case "Done": .green
        default: muted
        }
    }
}
struct ItemTable: View {
    @EnvironmentObject var planner: Planner
    @State private var sorting = [KeyPathComparator(\Item.tableDate)]
    var body: some View {
        Table(planner.visible.sorted(using:sorting), selection: $planner.selection, sortOrder:$sorting) {
            TableColumn("Title", value: \.title)
            TableColumn("Type",value: \.tableKind).width(52)
            TableColumn("Date",value: \.tableDate) { Text($0.date?.formatted(date: .abbreviated, time: .omitted) ?? "—") }
            TableColumn("Status",value: \.tableState)
        }.contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let item = planner.active.first(where: { $0.id == id }) {
                Button("Open details") { planner.select(id) }
                if item.kind == .task {
                    Button(item.completed ? "Reopen" : "Complete") { planner.toggle(item, selectSaved: false) }.disabled(item.readOnly)
                    if !item.completed {
                        Button("Find time…") { planner.findTime(for: item) }
                        if !item.isOnAgenda(on: .now) { Button("Plan for today") { planner.planForToday(item) } }
                        else if item.plannedDay != nil && !item.happens(on: .now) { Button("Remove from today") { planner.removeFromToday(item) } }
                    }
                }
            }
        }.onChange(of: planner.selection) { _,id in if id != nil { planner.openRail(.details) } }
    }
}
struct AnalyticsPage: View {
    @EnvironmentObject var planner: Planner
    var body: some View {
        let month = Calendar.current.dateInterval(of: .month, for: .now)!
        let active = planner.active
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(Date.now.formatted(.dateTime.month(.wide).year())).font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                    metric("Tasks created", icon: "plus.square", color: .blue, value: active.filter { $0.kind == .task && month.contains($0.created) }.count)
                    metric("Scheduled events", icon: "calendar", color: coral, value: active.filter { $0.kind == .event && $0.date.map(month.contains) == true }.count)
                }
                Text("Workspace totals").font(.headline).padding(.top, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                    metric("Completed tasks", icon: "checkmark.square", color: .blue, value: active.filter { $0.kind == .task && $0.completed }.count)
                    metric("Habits", icon: "flame", color: .teal, value: active.filter { $0.kind == .habit }.count)
                }
            }.padding(.horizontal, 23).padding(.vertical, 8)
        }
    }

    private func metric(_ title: String, icon: String, color: Color, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(value, format: .number).font(.system(size: 29, weight: .semibold)).monospacedDigit()
                Spacer()
                Image(systemName: icon).foregroundStyle(color).frame(width: 30, height: 30)
                    .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(title).font(.callout).foregroundStyle(muted)
        }.plannerCard().accessibilityElement(children: .combine)
    }
}

enum TaskListGroup: Hashable, Comparable {
    case inbox, overdue, today, tomorrow, later(Date), completed

    init(_ item: Item, now: Date = .now, calendar: Calendar = .current) {
        guard !item.completed else { self = .completed; return }
        guard let date = item.date else { self = .inbox; return }
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day < today { self = .overdue }
        else if day == today { self = .today }
        else if day == calendar.date(byAdding: .day, value: 1, to: today) { self = .tomorrow }
        else { self = .later(day) }
    }

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .overdue: "Overdue"
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .later(let date): date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .completed: "Completed"
        }
    }
}

struct TaskGroups: View {
    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                TaskGroupList(stacked: geometry.size.width < 490,
                              labelWidth: min(155, max(95, geometry.size.width * 0.21)),
                              scroll: scroll)
            }
        }
    }
}

// Group membership is part of a row's display identity. Completing a task replaces its
// open row with a Completed row, even when the task is the only visible search result.
private struct TaskListEntry: Identifiable {
    enum ID: Hashable {
        case heading(TaskListGroup)
        case task(TaskListGroup, UUID)
    }
    let group: TaskListGroup
    let item: Item?
    let headingCount: Int?
    let divider: Bool

    var id: ID { item.map { .task(group, $0.id) } ?? .heading(group) }
}

private struct TaskGroupList: View {
    @EnvironmentObject var planner: Planner
    @State private var collapsed: Set<TaskListGroup> = [.completed]
    let stacked: Bool
    let labelWidth: CGFloat
    let scroll: ScrollViewProxy

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        if entry.divider { Divider().padding(.vertical, 8) }
                        if let item = entry.item {
                            HStack(alignment: .top, spacing: 12) {
                                if !stacked {
                                    if let count = entry.headingCount {
                                        heading(entry.group, count: count, stacked: false)
                                            .frame(width: labelWidth, alignment: .leading)
                                    } else { Color.clear.frame(width: labelWidth, height: 1) }
                                }
                                ItemRow(item: item)
                            }
                        } else if let count = entry.headingCount {
                            heading(entry.group, count: count, stacked: stacked)
                        }
                    }
                }
            }.padding(.horizontal, stacked ? 14 : 22).padding(.vertical, 8)
        }
        .task(id: revealID) {
            guard let id = revealID, let item = planner.visible.first(where: { $0.id == id }) else { return }
            let group = TaskListGroup(item)
            collapsed.remove(group)
            await Task.yield()
            if !Task.isCancelled { scroll.scrollTo(TaskListEntry.ID.task(group, id), anchor: .center) }
        }
    }

    private var entries: [TaskListEntry] {
        let groups = Dictionary(grouping: planner.visible) { TaskListGroup($0) }
        var entries: [TaskListEntry] = []
        for group in groups.keys.sorted() {
            guard let tasks = groups[group] else { continue }
            let folded = collapsed.contains(group)
            let separateHeading = stacked || folded
            let divide = !entries.isEmpty
            if separateHeading {
                entries.append(TaskListEntry(group: group, item: nil, headingCount: tasks.count, divider: divide))
            }
            if !folded {
                for (index, task) in tasks.enumerated() {
                    let first = index == 0 && !separateHeading
                    entries.append(TaskListEntry(group: group, item: task, headingCount: first ? tasks.count : nil, divider: first && divide))
                }
            }
        }
        return entries
    }

    private func heading(_ group: TaskListGroup, count: Int, stacked: Bool) -> some View {
        Button {
            if collapsed.contains(group) { collapsed.remove(group) } else { collapsed.insert(group) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: collapsed.contains(group) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(muted)
                let layout = stacked ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                layout {
                    Text(group.title).font(.headline).foregroundStyle(group == .overdue ? coral : ink)
                    Text(count == 1 ? "1 task" : "\(count) tasks").font(.caption).foregroundStyle(muted)
                }
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(collapsed.contains(group) ? "Collapsed" : "Expanded")
    }

    private var revealID: UUID? {
        guard planner.lastCreatedTaskID == planner.selection, let item = planner.selected, planner.matches(item, planner.search) else { return nil }
        return item.id
    }
}
