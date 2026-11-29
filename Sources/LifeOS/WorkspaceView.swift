import SwiftUI
import AppKit

let shell = Color(red: 0.048, green: 0.048, blue: 0.055)
let coral = Color(red: 0.99, green: 0.29, blue: 0.20)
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
                .foregroundStyle(dark ? Color.white.opacity(0.7) : muted)
                .background(dark ? Color.white.opacity(0.07) : soft, in: Circle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }
}
struct PlannerSurface: ViewModifier {
    @AppStorage("appearance") private var appearance = "Woday"
    @Environment(\.colorScheme) private var system
    func body(content: Content) -> some View {
        content.foregroundStyle(ink).tint(coral).background(paper)
            .environment(\.colorScheme, appearance == "Dark" ? .dark : appearance == "System" ? system : .light)
    }
}
struct PaperPanel: ViewModifier {
    @AppStorage("appearance") var appearance = "Woday"
    @Environment(\.colorScheme) var system
    func body(content: Content) -> some View {
        content.foregroundStyle(ink).background(paper, in: RoundedRectangle(cornerRadius: 17))
            .clipShape(RoundedRectangle(cornerRadius: 17)).environment(\.colorScheme, appearance == "Dark" ? .dark : appearance == "System" ? system : .light)
    }
}
struct WorkspaceView: View {
    @EnvironmentObject var planner: Planner
    @State private var upcomingType: ItemKind?
    @State private var upcomingCompleted = true
    @State private var filtersOpen = false
    @AppStorage("calendar.span") private var calendarSpan = 3
    @State private var libraryOpen = true
    @State private var morePagesOpen = false
    @State private var queuePosition: UUID?
    @State private var queueDraft = ""
    @State private var inboxDraft = ""
    @State private var newView = false
    @State private var viewName = ""
    @FocusState private var filterFocus: Bool
    var body: some View {
        GeometryReader { geo in
            let sidebarWidth = min(245, max(155, geo.size.width * 0.18))
            let railWidth = min(410, max(238, geo.size.width * 0.246))
            VStack(spacing: 0) {
                topBar(searchWidth: min(395, max(155, geo.size.width - 560)))
                HStack(spacing: 11) {
                    if planner.showSidebar { sidebar.frame(width: sidebarWidth - 11) }
                    mainPanel.frame(maxWidth: .infinity, maxHeight: .infinity).modifier(PaperPanel())
                    if planner.showRail && geo.size.width >= 950 {
                        rightPane.frame(width: railWidth)
                    }
                }.overlay(alignment: .trailing) {
                    if planner.showRail && geo.size.width < 950 {
                        rightPane.frame(width: 285).shadow(color: .black.opacity(0.22), radius: 10, x: -3)
                    }
                }.padding(.horizontal, 11).padding(.bottom, 10)
            }.background(shell).ignoresSafeArea(.container, edges: .top)
                .onChange(of: geo.size.width < 950, initial: true) { _, narrow in
                    planner.resizeWorkspace(compact: narrow)
                }
        }.frame(minWidth: 770, minHeight: 535)
        .sheet(item:$planner.scheduling) { FindTimeView(request:$0) }
        .sheet(isPresented:$planner.reviewing) { DailyReviewView(day:planner.day) }
        .sheet(isPresented: $planner.connections) { ConnectionsView() }
        .sheet(isPresented: $planner.importing) { ImportView() }
        .sheet(isPresented: $planner.capture, onDismiss: planner.finishCapture) { LauncherView(initialKind: planner.creationKind) }
        .sheet(item: $planner.editor) { editor in EditItemView(editor: editor) }
        .alert("LifeOS", isPresented: Binding(get: { planner.message != nil }, set: { if !$0 { planner.message = nil } })) {
            Button("OK") { planner.message = nil }
        } message: { Text(planner.message ?? "") }
        .alert("Save this view", isPresented: $newView) {
            TextField("View name", text: $viewName)
            Button("Save") { planner.saveView(name: viewName.trimmingCharacters(in: .whitespacesAndNewlines)); viewName = "" }.disabled(viewName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }
    @ViewBuilder private var rightPane: some View {
        Group {
            switch planner.rail {
            case .queue: TaskQueueView(position: $queuePosition, draft: $queueDraft)
            case .assistant: AssistantView(chat: planner.chat)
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
                ToolButton(icon: "plus", hint: "Quick capture", dark: true) { planner.capture = true }
                ToolButton(icon: "sparkles", hint: "AI Assistant", dark: true) {
                    if planner.showRail && planner.rail == .assistant { planner.closeRail() }
                    else { planner.openRail(.assistant) }
                }
                ToolButton(icon: "sidebar.right", hint: "Task queue", dark: true) {
                    if planner.showRail && planner.rail == .queue { planner.closeRail() }
                    else { planner.openRail(.queue) }
                }.accessibilityIdentifier("queue-toolbar")
            }
            WorkspaceToolbarCenter(timer: planner.focus).frame(width: searchWidth)
        }.padding(.horizontal, 10).frame(height: 58)
    }
    private let primaryPages: [Page] = [.today, .calendar, .upcoming, .inbox, .tasks]
    private let morePages: [Page] = [.events, .favorites, .analytics, .trash]

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(primaryPages, id: \.self) { nav($0) }
                    sidebarDisclosure("Library", icon: "books.vertical", expanded: $libraryOpen)
                    if libraryOpen {
                        ForEach([Page.habits, .notes, .collections, .trainingNutrition], id: \.self) { nav($0) }
                        if case .collection = planner.page { nav(planner.page, title: planner.title) }
                        if !planner.folderNames.isEmpty {
                            sidebarMenu("Projects", icon: "folder") {
                                ForEach(planner.folderNames, id: \.self) { name in Button(name) { planner.navigate(.folder(name)) } }
                            }
                        }
                        if !planner.tagNames.isEmpty {
                            sidebarMenu("Tags", icon: "tag") {
                                ForEach(planner.tagNames, id: \.self) { name in Button(name) { planner.navigate(.tag(name)) } }
                            }
                        }
                        if !planner.savedViews.isEmpty {
                            sidebarMenu("Saved views", icon: "bookmark") {
                                ForEach(planner.savedViews) { item in Button(item.name) { planner.navigate(.saved(item.id)) } }
                            }
                        }
                        if case .saved = planner.page { nav(planner.page, title: planner.title) }
                    }
                    sidebarDisclosure("More", icon: "ellipsis.circle", expanded: $morePagesOpen)
                    if morePagesOpen { ForEach(morePages, id: \.self) { nav($0) } }
                }.padding(.top, 1)
            }
            HStack {
                Menu {
                    Button("Planner assistant…") { planner.openRail(.assistant) }
                    Divider()
                    Button("Import files…") { planner.importing = true }
                    Button("Export items as CSV…") { planner.exportCSV() }
                    Button("Import workspace…") { planner.importArchive() }
                    Button("Export workspace…") { planner.exportArchive() }
                } label: { Image(systemName: "ellipsis").frame(width: 30, height: 28) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Workspace actions").help("Workspace actions")
                Spacer()
                Button { planner.connections = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 28, height: 28) }
                    .buttonStyle(.plain).accessibilityLabel("Settings").help("Connections & settings")
            }.foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 9)
        }.environment(\.colorScheme, .dark)
            .onChange(of: planner.page, initial: true) { _, page in
                switch page {
                case .saved, .collection, .folder, .tag, .trainingNutrition, .habits, .notes, .collections: libraryOpen = true
                default: if morePages.contains(page) { morePagesOpen = true }
                }
            }
    }

    private func sidebarMenu<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            sidebarRow(title, icon: icon, color: .gray, chevron: "chevron.right")
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(title)
    }

    private func sidebarDisclosure(_ title: String, icon: String, expanded: Binding<Bool>) -> some View {
        Button { expanded.wrappedValue.toggle() } label: {
            sidebarRow(title, icon: icon, color: .gray, chevron: expanded.wrappedValue ? "chevron.down" : "chevron.right")
        }.buttonStyle(.plain).accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
    }

    private func sidebarRow(_ title: String, icon: String, color: Color, chevron: String? = nil) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 17)
            Text(title).lineLimit(title == Page.trainingNutrition.label ? 2 : 1)
            Spacer(minLength: 0)
            if let chevron { Image(systemName: chevron).font(.system(size: 9, weight: .semibold)).foregroundStyle(.gray) }
        }.foregroundStyle(.white.opacity(0.8)).padding(.horizontal, 12).frame(height: 31).contentShape(Rectangle())
    }

    private func nav(_ page: Page, title: String? = nil) -> some View {
        let selected = planner.page == page
        let color: Color = selected || page == .today ? coral : .gray
        return Button { planner.navigate(page) } label: {
            sidebarRow(title ?? page.label, icon: page.symbol, color: color)
                .fontWeight(selected ? .semibold : .regular)
                .background(selected ? Color.white.opacity(0.09) : .clear, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).help(title ?? page.label)
    }
    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(planner.page == .calendar ? calendarTitle : planner.title).font(.system(size: 31, weight: .bold)).tracking(-1.2)
                    if [.today,.upcoming,.calendar].contains(planner.page) {
                        Text(planner.page == .upcoming ? (Calendar.current.isDateInToday(planner.day) ? "Next 30 days" : "30 days from " + planner.day.formatted(.dateTime.month().day())) : planner.page == .calendar ? planner.day.formatted(.dateTime.year()) : planner.day.formatted(.dateTime.year().month(.wide).day())).foregroundStyle(muted).font(.callout)
                    }
                }
                Spacer()
                if planner.page == .tasks || planner.page == .today {
                    PomodoroButton(timer: planner.focus)
                }
                if planner.page == .upcoming {
                    Menu {
                        Picker("Show", selection: $upcomingType) {
                            Text("All items").tag(ItemKind?.none)
                            ForEach([ItemKind.task, .event, .habit, .note], id: \.self) { kind in Text(kind.label).tag(Optional(kind)) }
                        }
                        Toggle("Include completed", isOn: $upcomingCompleted)
                        Divider()
                        Button("Previous 30 days") { step(-1) }
                        Button("Next 30 days") { step(1) }
                        Button("Return to today") { planner.day = .now }
                    } label: { Image(systemName: "line.3.horizontal.decrease").foregroundStyle(upcomingType != nil || !upcomingCompleted ? coral : muted).frame(width: 26, height: 26).background(soft, in: Circle()) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Filter upcoming items and change date range")
                    HStack(spacing: 1) {
                        upcomingMode(true, icon: "rectangle.split.3x1", title: "Board")
                        upcomingMode(false, icon: "list.bullet", title: "Agenda")
                    }.padding(2).background(soft, in: Capsule())
                } else if [.today,.calendar].contains(planner.page) {
                    if planner.page == .today {
                        Button("Daily review") { planner.reviewing = true }
                            .buttonStyle(PlannerActionStyle()).fixedSize()
                    }
                    if planner.page == .calendar {
                        Menu(calendarSpan == 0 ? "Month" : calendarSpan == 7 ? "Week" : "\(calendarSpan) days") {
                            ForEach([2,3,4,7,0],id:\.self) { n in Button(n == 0 ? "Month" : n == 7 ? "Week" : "\(n) days") { calendarSpan = n } }
                        }.menuStyle(.borderlessButton).fixedSize().font(.caption.bold()).padding(.horizontal,8).frame(height:27).background(soft,in:Capsule())
                    }
                    Button("Today") { planner.day = .now }.buttonStyle(.plain).font(.caption.bold()).foregroundStyle(muted)
                        .padding(.horizontal, 11).frame(height: 27).background(soft, in: Capsule())
                    ToolButton(icon: "chevron.left", hint: "Previous") { step(-1) }
                    ToolButton(icon: "chevron.right", hint: "Next") { step(1) }
                } else if planner.page != .trash && planner.page != .trainingNutrition && planner.page != .analytics {
                    ToolButton(icon:"line.3.horizontal.decrease",hint:"Filter and save view") { filtersOpen.toggle() }
                    if planner.page == .tasks {
                        HStack(spacing: 1) {
                            ForEach(Layout.allCases, id: \.self) { layout in
                                Button { planner.layout = layout } label: {
                                    Image(systemName: layout == .list ? "list.bullet" : layout == .table ? "tablecells" : "rectangle.split.3x1")
                                        .frame(width: 26, height: 23)
                                        .foregroundStyle(planner.layout == layout ? paper : muted)
                                        .background(planner.layout == layout ? ink : .clear, in: Capsule())
                                }.buttonStyle(.plain).help(layout.rawValue.capitalized)
                                    .accessibilityLabel(layout.rawValue.capitalized + " view")
                                    .accessibilityAddTraits(planner.layout == layout ? .isSelected : [])
                            }
                        }.padding(2).background(soft, in: Capsule())
                    } else {
                        Menu {
                            ForEach(Layout.allCases,id:\.self) { option in Button(option.rawValue.capitalized) { planner.layout = option } }
                        } label: { Image(systemName:planner.layout == .list ? "list.bullet" : planner.layout == .table ? "tablecells" : "rectangle.split.3x1") }
                        .menuStyle(.borderlessButton).fixedSize().padding(.horizontal,7).frame(height:27).background(soft,in:Capsule()).help("Change layout")
                    }
                    if case .collection = planner.page {
                        Button("Add item") { planner.createOnPage() }.buttonStyle(PlannerActionStyle())
                    } else if planner.page != .tasks { ToolButton(icon: "plus", hint: planner.creationLabel) { planner.createOnPage() }.accessibilityIdentifier("page-create") }
                }
            }.padding(.horizontal, 23).padding(.top, 22).padding(.bottom, 13)
            if case .folder(let folder) = planner.page { ProjectResumeCard(folder:folder).id(folder) }
            if planner.page == .today || planner.page == .calendar {
                CalendarPage(singleDay: planner.page == .today)
                if let receipt = planner.bookingReceipt {
                    HStack {
                        Image(systemName: "calendar.badge.checkmark").foregroundStyle(coral)
                        Text(receipt.title).lineLimit(1)
                        if let date = receipt.date { Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(muted) }
                        Spacer()
                        Button("Undo") { planner.undoBooking(receipt) }.buttonStyle(.link)
                        ToolButton(icon: "xmark", hint: "Dismiss booking confirmation") { planner.bookingReceipt = nil }
                    }.font(.callout).padding(.horizontal, 16).padding(.vertical, 6).background(soft)
                }
            }
            else if planner.page == .trainingNutrition { TrainingNutritionView() }
            else if planner.page == .upcoming {
                UpcomingAgenda(board: planner.upcomingBoard, kind: $upcomingType, includeCompleted: $upcomingCompleted)
            }
            else if planner.page == .analytics { AnalyticsPage() }
            else {
                if planner.page != .trash && (filtersOpen || !planner.search.isEmpty) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(muted)
                        TextField("Filter items", text: $planner.search).textFieldStyle(.plain).focused($filterFocus)
                        if planner.page != .tasks {
                            Picker("Layout", selection: $planner.layout) { ForEach(Layout.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }.labelsHidden().fixedSize()
                        }
                        ToolButton(icon: "bookmark", hint: "Save view") { newView = true }
                    }.padding(.horizontal, 22).padding(.bottom, 8)
                }
                if planner.page == .tasks { TaskEntryBar() }
                if planner.page == .inbox {
                    HStack {
                        Image(systemName: "tray.and.arrow.down").foregroundStyle(coral)
                        TextField("Capture in Inbox…", text: $inboxDraft).textFieldStyle(.plain).onSubmit {
                            guard !inboxDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            do { _ = try planner.addInboxTask(inboxDraft); inboxDraft = "" }
                            catch { planner.message = error.localizedDescription }
                        }
                    }.padding(10).background(soft, in: RoundedRectangle(cornerRadius: 9))
                        .padding(.horizontal, 22).padding(.bottom, 8)
                }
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
                } else if planner.layout == .board { BoardView() }
                else if planner.layout == .table { ItemTable() }
                else if planner.page == .tasks { TaskGroups() }
                else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(planner.visible) { item in ItemRow(item: item) }
                    }.padding(.horizontal, 15).padding(.vertical, 7) }
                }
            }
        }.onChange(of: planner.day) { old, new in
            if !Calendar.current.isDate(old, equalTo: new, toGranularity: .month) { planner.refresh() }
        }
    }
    private var showsEmptyCreate: Bool {
        switch planner.page { case .trash, .tasks, .favorites, .saved: false; default: true }
    }

    private var emptyTitle: String {
        switch planner.page {
        case .habits: "No habits yet"
        case .notes: "No notes yet"
        case .events: "No events yet"
        case .tasks: "No tasks yet"
        case .collections: "No collections yet"
        case .inbox: "Your inbox is clear"
        case .favorites: "No favorites yet"
        case .trash: "Trash is empty"
        case .saved: "No items match this view"
        case .folder: "This folder is empty"
        case .tag: "No items with this tag"
        case .collection: "This collection is empty"
        default: "Nothing scheduled"
        }
    }

    private func upcomingMode(_ board: Bool, icon: String, title: String) -> some View {
        Button { planner.upcomingBoard = board } label: {
            Image(systemName: icon).frame(width: 25, height: 22)
                .foregroundStyle(planner.upcomingBoard == board ? paper : muted)
                .background(planner.upcomingBoard == board ? ink : .clear, in: Capsule())
        }.buttonStyle(.plain).accessibilityLabel(title).help(title)
            .accessibilityAddTraits(planner.upcomingBoard == board ? .isSelected : [])
    }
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
