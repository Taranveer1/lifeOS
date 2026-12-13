import SwiftUI
import AppKit

let shell = Color(red: 0.048, green: 0.048, blue: 0.055)
let coral = adaptive(NSColor(red: 0.025, green: 0.47, blue: 0.40, alpha: 1), NSColor(red: 0.40, green: 0.85, blue: 0.75, alpha: 1))
func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua,.darkAqua]) == .darkAqua ? dark : light
    })
}
let paper = adaptive(NSColor(red: 0.992, green: 0.989, blue: 0.982, alpha: 1), NSColor(white: 0.12, alpha: 1))
let muted = adaptive(NSColor(white: 0.40, alpha: 1), NSColor(white: 0.70, alpha: 1))
let ink = adaptive(NSColor(white: 0.095, alpha: 1), .white)
let soft = adaptive(NSColor(white: 0.95, alpha: 1), NSColor(white: 0.19, alpha: 1))

struct ToolButton: View {
    var icon: String
    var hint: String
    var dark = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .frame(width: dark ? 33 : 27, height: dark ? 33 : 27)
                .foregroundStyle(dark ? ink.opacity(0.7) : muted)
                .background(dark ? ink.opacity(0.07) : soft, in: Circle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }
}
struct PlannerSurface: ViewModifier {
    @AppStorage("appearance") private var appearance = "Dark"
    @Environment(\.colorScheme) private var system
    func body(content: Content) -> some View {
        content.foregroundStyle(ink).tint(coral).background(paper)
            .environment(\.colorScheme, appearance == "Dark" ? .dark : appearance == "System" ? system : .light)
    }
}
struct PaperPanel: ViewModifier {
    @AppStorage("appearance") var appearance = "Dark"
    @Environment(\.colorScheme) var system
    func body(content: Content) -> some View {
        content.foregroundStyle(ink).tint(coral).background(paper, in: RoundedRectangle(cornerRadius: 17))
            .clipShape(RoundedRectangle(cornerRadius: 17)).environment(\.colorScheme, appearance == "Dark" ? .dark : appearance == "System" ? system : .light)
    }
}
struct WorkspaceView: View {
    @AppStorage("appearance") private var appearance = "Dark"
    @Environment(\.colorScheme) private var system
    @EnvironmentObject var planner: Planner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var newListAfterSearch = false
    @State private var listEditor = false
    @State private var editingList: String?
    @State private var catalog = false
    private struct SharingRequest: Identifiable {
        let id = UUID()
        var list: String?
    }
    @State private var sharingRequest: SharingRequest?
    @State private var filterShown = false
    @State private var boardFilter = BoardTaskFilter()
    @State private var boardView = "Board"
    @State private var listSwitcher = false
    @AppStorage("calendar.span") private var calendarSpan = 3
    @State private var backlogDraft = ""
    @State private var backlogReceipt: String?
    var body: some View {
        GeometryReader { geo in
            let sidebarWidth = min(218, max(155, geo.size.width * 0.18))
            let railWidth = min(410, max(238, geo.size.width * 0.27))
            VStack(spacing: 0) {
                topBar(searchWidth: min(395, max(155, geo.size.width - 560)))
                HStack(spacing: 11) {
                    if planner.showSidebar && !planner.connections { sidebar.padding(6).frame(width: sidebarWidth - 11).background(paper.opacity(0.55), in: RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(ink.opacity(0.09)).allowsHitTesting(false) }.transition(.move(edge: .leading).combined(with: .opacity)) }
                    if !planner.showSidebar && !planner.connections {
                        VStack(spacing: 8) {
                            railButton("Home", "house") { planner.navigate(.home) }
                            railButton("Task board", "rectangle.split.3x1") { openBoard() }
                            railButton("Calendar", "calendar") { planner.navigate(.calendar) }
                            railButton("Notes", "note.text") { planner.navigate(.notes) }
                            railButton("Analytics", "chart.bar") { planner.navigate(.analytics) }
                            railButton("Search", "magnifyingglass") { planner.capture = true }
                            Spacer()
                            utilityMenu(compact: true)
                        }.padding(5).background(paper, in: RoundedRectangle(cornerRadius: 12))
                    }
                    Group { if planner.connections { ConnectionsView(embedded: true) } else { mainPanel } }.frame(maxWidth: .infinity, maxHeight: .infinity).modifier(PaperPanel())
                    if !planner.connections && planner.showRail && geo.size.width >= 950 {
                        rightPane.frame(width: railWidth).transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }.overlay(alignment: .trailing) {
                    if !planner.connections && planner.showRail && geo.size.width < 950 {
                        rightPane.frame(width: 285).shadow(color: .black.opacity(0.22), radius: 10, x: -3)
                    }
                }.animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: planner.showRail)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: planner.showSidebar)
                    .padding(.horizontal, 11).padding(.bottom, 10)
            }.background(adaptive(NSColor(white: 0.93, alpha: 1), NSColor(white: 0.052, alpha: 1))).ignoresSafeArea(.container, edges: .top)
                .onChange(of: geo.size.width < 950, initial: true) { _, narrow in
                    planner.resizeWorkspace(compact: narrow)
                }
        }.environment(\.colorScheme, appearance == "Dark" ? .dark : appearance == "System" ? system : .light).overlay(alignment: .bottom) {
            if let title = backlogReceipt {
                HStack {
                    Image(systemName: "checkmark.circle")
                    Text("Added to backlog · " + title).lineLimit(1)
                    if planner.page != .plan {
                        Button("View board") { openBoard(); backlogReceipt = nil }
                    }
                    Button { backlogReceipt = nil } label: { Image(systemName: "xmark") }.accessibilityLabel("Dismiss")
                }.padding(10).background(.regularMaterial, in: Capsule()).padding(.bottom, 20)
            }
        }.task(id: backlogReceipt) {
            guard backlogReceipt != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { backlogReceipt = nil }
        }.frame(minWidth: 770, minHeight: 535)
        .sheet(item:$planner.scheduling) { FindTimeView(request:$0) }
        .onChange(of: planner.pendingListInvitation) { _, value in if value != nil { sharingRequest = SharingRequest() } }
        .sheet(isPresented: $planner.reviewingFollowUps) { FollowUpReview().environmentObject(planner) }
        .sheet(item: $sharingRequest) { request in SharedListSettings(initialList: request.list).environmentObject(planner) }
        .sheet(isPresented: $listEditor) { ListAppearanceEditor(original: editingList).environmentObject(planner) }
        .sheet(isPresented: $catalog) { IntegrationCatalog().environmentObject(planner) }
        .sheet(isPresented: $planner.capture, onDismiss: {
            planner.finishCapture()
            if newListAfterSearch { newListAfterSearch = false; editingList = nil; listEditor = true }
        }) { LauncherView(initialKind: planner.creationKind) { newListAfterSearch = true } }
        .sheet(item: $planner.editor) { editor in EditItemView(editor: editor) }
        .alert("LifeOS", isPresented: Binding(get: { planner.message != nil }, set: { if !$0 { planner.message = nil } })) {
            Button("OK") { planner.message = nil }
        } message: { Text(planner.message ?? "") }

    }
    @ViewBuilder private var rightPane: some View {
        Group {
            switch planner.rail {
            case .assistant, .queue: AssistantView(chat: planner.chat)
            case .inbox, .details: RailView()
            }
        }.frame(maxHeight: .infinity).modifier(PaperPanel())
    }

    private func topBar(searchWidth: CGFloat) -> some View {
        ZStack {
            HStack(spacing: 7) {
                Spacer().frame(width: 72)
                ToolButton(icon: "sidebar.left", hint: "Toggle sidebar", dark: true) { planner.showSidebar.toggle() }
                ToolButton(icon: "chevron.left", hint: "Back", dark: true) { planner.back() }.disabled(!planner.canGoBack).opacity(planner.canGoBack ? 1 : 0.45)
                ToolButton(icon: "chevron.right", hint: "Forward", dark: true) { planner.forward() }.disabled(!planner.canGoForward).opacity(planner.canGoForward ? 1 : 0.45)
                Spacer()
                if planner.page != .plan {
                    Button { planner.backlogCapture.toggle() } label: {
                        Label("Add task", systemImage: "plus").font(.callout.weight(.semibold))
                            .padding(.horizontal, 14).frame(height: 33)
                            .foregroundStyle(shell).background(primaryActionFill, in: Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("add-backlog-task")
                        .popover(isPresented: $planner.backlogCapture, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Add to backlog").font(.headline)
                                backlogEntry(autofocus: true)
                            }.padding(16).frame(width: 360).modifier(PlannerSurface())
                        }
                }
                ToolButton(icon: "sparkles", hint: "Planner assistant", dark: true) {
                    if planner.showRail && planner.rail == .assistant { planner.closeRail() }
                    else { planner.openRail(.assistant) }
                }
            }
            WorkspaceToolbarCenter(timer: planner.focus).frame(width: searchWidth)
        }.padding(.horizontal, 10).frame(height: 43)
    }

    private func railButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 29, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(muted).accessibilityLabel(title).help(title)
    }

    private var sidebar: some View {
        let counts = Dictionary(grouping: planner.active.filter { $0.kind == .task && !$0.completed }, by: \.folder).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 6) {
            nav(.home)
            Button { openBoard() } label: {
                sidebarRow("Task board", icon: Page.plan.symbol, color: coral, selected: planner.page == .plan && planner.boardList == nil)
                    .background(planner.page == .plan && planner.boardList == nil ? ink.opacity(0.09) : .clear, in: Capsule())
            }.buttonStyle(.plain)
            nav(.calendar)
            nav(.notes)
            nav(.analytics)
            Button { planner.capture = true } label: {
                HStack {
                    Image(systemName: "magnifyingglass").frame(width: 17)
                    Text("Search"); Spacer(); Text("⌘F").font(.caption)
                }.foregroundStyle(muted).padding(.horizontal, 12).frame(height: 31).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { catalog = true } label: { sidebarRow("Integrations", icon: "square.grid.3x3", color: muted) }.buttonStyle(.plain)
            Divider()
            HStack {
                Text("LISTS").font(.caption.bold())
                Spacer()
                Button { editingList = nil; listEditor = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New list")
            }.foregroundStyle(.secondary).padding(.horizontal, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(planner.folderNames, id: \.self) { name in listRow(name, count: counts[name] ?? 0) }
                }
            }
            Divider()
            utilityMenu(compact: false)
        }
    }

    private func openBoard() {
        planner.boardList = nil
        boardFilter = BoardTaskFilter()
        boardView = "Board"
        filterShown = false
        planner.navigate(.plan)
    }

    private func utilityMenu(compact: Bool) -> some View {
        Menu {
            Button("Settings") { planner.connections = true }
            if compact { Button("Integrations") { catalog = true } }
            Button("Shared lists") { sharingRequest = SharingRequest() }
            Divider()
            Button("Archive") { planner.navigate(.archive) }
            Button("Trash") { planner.navigate(.trash) }
        } label: {
            if compact { Image(systemName: "ellipsis.circle").frame(width: 29, height: 30) }
            else { sidebarRow("More", icon: "ellipsis.circle", color: muted) }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).accessibilityLabel("More workspace options").help("More workspace options")
    }

    private func listRow(_ name: String, count: Int) -> some View {
        Button { planner.connections = false; planner.boardList = name; planner.navigate(.plan) } label: {
            HStack(spacing: 9) {
                ListGlyph(style: planner.listStyle(name)).frame(width: 18, height: 18)
                Text(name).lineLimit(1); Spacer()
                Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(muted)
                if planner.sharedLists.contains(where: { $0.name == name }) { Image(systemName: "person.2").font(.caption2) }
            }.padding(.horizontal, 12).frame(height: 31).contentShape(Rectangle())
                .background((planner.page == .plan && planner.boardList == name) ? ink.opacity(0.08) : .clear, in: Capsule())
        }.buttonStyle(.plain).contextMenu {
            Button("List appearance…") { editingList = name; listEditor = true }
        }
    }

    private func backlogEntry(autofocus: Bool = false) -> some View {
        BacklogEntry(text: $backlogDraft, autofocus: autofocus, folder: planner.page == .plan ? planner.boardList ?? "" : "") { task in
            backlogReceipt = task.title
            planner.backlogCapture = false
        }
    }

    private func sidebarRow(_ title: String, icon: String, color: Color, selected: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 17)
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
        }.font(.system(size: 13, weight: .medium)).foregroundStyle(ink.opacity(selected ? 0.98 : 0.67)).padding(.horizontal, 12).frame(height: 31).contentShape(Rectangle())
    }

    private func nav(_ page: Page, title: String? = nil) -> some View {
        let selected = planner.page == page
        let color: Color = selected ? coral : .gray
        return Button { planner.navigate(page) } label: {
            sidebarRow(title ?? page.label, icon: page.symbol, color: color, selected: selected)
                .fontWeight(selected ? .semibold : .regular)
                .background(selected ? ink.opacity(0.09) : .clear, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).help(title ?? page.label)
    }
    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    if planner.page == .plan {
                        Button { listSwitcher.toggle() } label: {
                            HStack(spacing: 8) {
                                ListGlyph(style: planner.boardList.map(planner.listStyle) ?? [:]).frame(width: 25, height: 25).background(soft, in: RoundedRectangle(cornerRadius: 6))
                                Text(planner.boardList ?? "All tasks").lineLimit(1).font(.system(size: 27, weight: .bold)).tracking(-0.8)
                                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(muted)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Switch task list")
                            .popover(isPresented: $listSwitcher) {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach([String?.none] + planner.folderNames.map(Optional.some), id: \.self) { name in
                                            Button {
                                                planner.boardList = name; listSwitcher = false
                                            } label: {
                                                HStack {
                                                    if let name { ListGlyph(style: planner.listStyle(name)).frame(width: 18, height: 18) }
                                                    else { Image(systemName: "square.stack").foregroundStyle(.mint) }
                                                    Text(name ?? "All tasks"); Spacer()
                                                    if planner.boardList == name { Image(systemName: "checkmark").foregroundStyle(.mint) }
                                                }.padding(5).contentShape(Rectangle())
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }.frame(width: 205, height: min(270, CGFloat(planner.folderNames.count + 1) * 32)).padding(9).modifier(PlannerSurface())
                            }
                    } else {
                        Text(planner.page == .lists ? "All lists" : planner.page == .analytics ? "Productivity analytics" : planner.page == .calendar ? calendarTitle : planner.title)
                            .font(.system(size: 31, weight: .bold)).tracking(-1.2)
                    }
                    if planner.page == .calendar {
                        Text(planner.day.formatted(.dateTime.year())).foregroundStyle(muted).font(.callout)
                    }
                }
                Spacer()
                if planner.page == .plan {
                    PlannerTabs(label: "Task view", choices: ["Board", "Matrix", "Calendar"], selection: $boardView)
                    Button { sharingRequest = SharingRequest(list: planner.boardList) } label: { Label("Share", systemImage: "person.2").fixedSize() }
                        .buttonStyle(PlannerActionStyle()).accessibilityIdentifier("list-sharing")
                    Menu {
                        Button("Filter tasks") { filterShown.toggle() }
                        if let name = planner.boardList { Button("List settings") { editingList = name; listEditor = true } }
                        Divider()
                        Button("Undo planner edit") { planner.undoEdit() }.disabled(!planner.canUndoEdit)
                        Button("Redo planner edit") { planner.redoEdit() }.disabled(!planner.canRedoEdit)
                    } label: { Image(systemName: "ellipsis.circle").frame(width: 26, height: 30) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Board options")
                } else if planner.page == .calendar {
                    Menu(calendarSpan == 0 ? "Month" : calendarSpan == 7 ? "Week" : "\(calendarSpan) days") {
                        ForEach([2,3,4,7,0], id: \.self) { n in Button(n == 0 ? "Month" : n == 7 ? "Week" : "\(n) days") { calendarSpan = n } }
                    }.fixedSize()
                    Button("Today") { planner.day = .now }
                    ToolButton(icon: "chevron.left", hint: "Previous") { step(-1) }
                    ToolButton(icon: "chevron.right", hint: "Next") { step(1) }
                    ToolButton(icon: "plus", hint: "New event") { planner.createOnPage() }
                } else if planner.page == .notes {
                    Button { planner.reviewingFollowUps = true } label: { Label("Find follow-ups", systemImage: "sparkles") }
                        .buttonStyle(PlannerActionStyle()).accessibilityIdentifier("review-notes")
                    ToolButton(icon: "plus", hint: "New note") { planner.createOnPage() }
                }
            }.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
            if planner.page == .plan && (filterShown || !boardFilter.isEmpty) {
                HStack {
                    TextField("Filter tasks", text: $boardFilter.text).textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                    Picker("Dates", selection: $boardFilter.date) {
                        ForEach(BoardTaskFilter.Dates.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize()
                    Picker("Est. time", selection: $boardFilter.estimate) {
                        ForEach(BoardTaskFilter.Estimate.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize()
                    Button("Clear") { boardFilter = BoardTaskFilter() }.disabled(boardFilter.isEmpty)
                    Spacer()
                    Button { filterShown = false; boardFilter = BoardTaskFilter() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close filters")
                }.padding(.horizontal, 20).padding(.bottom, 10)
            }
            if planner.page == .plan { TaskPlanningBoard(timer: planner.focus, draft: $backlogDraft, filter: boardFilter, boardView: $boardView).onChange(of: planner.boardList) { boardFilter = BoardTaskFilter() }.onChange(of: planner.backlogCapture) { if planner.backlogCapture { boardFilter = BoardTaskFilter() } } }
            else if planner.page == .calendar {
                CalendarPage()
                if let receipt = planner.bookingReceipt {
                    HStack {
                        Label(receipt.title, systemImage: "calendar.badge.checkmark").lineLimit(1)
                        Spacer()
                        Button("Undo") { planner.undoBooking(receipt) }
                        ToolButton(icon: "xmark", hint: "Dismiss booking confirmation") { planner.bookingReceipt = nil }
                    }.padding(8).background(soft)
                }
            }
            else if planner.page == .home { WorkspaceHome(openBoard: openBoard) }
            else if planner.page == .lists { ListLibrary() }
            else if planner.page == .analytics { FocusReports(timer: planner.focus) }
            else if planner.page == .archive {
                if planner.archivedItems.isEmpty {
                    ContentUnavailableView("Archive is empty", systemImage: "archivebox")
                } else {
                    List(planner.archivedItems) { item in
                        HStack { Text(item.title); Spacer(); Button("Restore") { planner.archive(item, restore: true) } }
                    }.scrollContentBackground(.hidden)
                }
            }
            else {
                if planner.visible.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: planner.page.symbol).font(.system(size: 24, weight: .medium))
                            .foregroundStyle(muted).frame(width: 54, height: 54).background(soft, in: RoundedRectangle(cornerRadius: 16))
                        Text(planner.search.isEmpty ? emptyTitle : "No matching items").font(.title3.weight(.semibold))
                        if !planner.search.isEmpty { Button("Clear filter") { planner.search = "" }.buttonStyle(PlannerActionStyle()) }
                        else if showsEmptyCreate {
                            Button(planner.creationLabel) { planner.createOnPage() }.buttonStyle(PlannerActionStyle(primary: true))
                                .accessibilityIdentifier("empty-create")
                        }
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(planner.visible) { item in ItemRow(item: item) }
                    }.padding(.horizontal, 15).padding(.vertical, 7) }
                }
            }
        }.onChange(of: planner.day) { old, new in
            if !Calendar.current.isDate(old, equalTo: new, toGranularity: .month) { planner.refresh() }
        }
    }
    private var showsEmptyCreate: Bool { planner.page == .notes }
    private var emptyTitle: String { planner.page == .notes ? "No notes yet" : "Trash is empty" }

    private var calendarTitle: String {
        let cal = Calendar.current
        if calendarSpan == 0 { return planner.day.formatted(.dateTime.month(.wide)) }
        let start = calendarSpan == 7 ? cal.dateInterval(of:.weekOfYear,for:planner.day)!.start : planner.day
        let end = cal.date(byAdding:.day,value:calendarSpan-1,to:start)!
        return start.formatted(.dateTime.month(.abbreviated).day()) + " – " + (cal.isDate(start,equalTo:end,toGranularity:.month) ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day()))
    }
    private func step(_ delta: Int) {
        let isMonth = planner.page == .calendar && calendarSpan == 0
        let days = planner.page == .calendar ? max(1, calendarSpan) : planner.page == .upcoming ? 30 : 1
        planner.day = Calendar.current.date(byAdding: isMonth ? .month : .day, value: isMonth ? delta : delta * days, to: planner.day)!
    }
}
struct SummaryPill: View {
    let text: String
    let icon: String
    let color: Color
    init(_ text: String, icon: String, color: Color) {
        self.text = text; self.icon = icon; self.color = color
    }
    var body: some View {
        Label(text, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3).background(color.opacity(0.11), in: Capsule())
    }
}
