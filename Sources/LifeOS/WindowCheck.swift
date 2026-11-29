#if DEBUG
import AppKit
import SwiftUI
import Vision

/// Captures the app's own rendered window in demo mode without recording the desktop.
@MainActor enum WindowCheck {
    private enum CheckRegion { case toolbar, sidebar, main, taskGroups, launcherResults, whole }

    // Match visible text only in this demo window. Coordinates are normalized from the top left.
    private static func textPoint(_ title: String, in view: NSView, region: CheckRegion, exact: Bool = false, leadingOffset: CGFloat? = nil) throws -> CGPoint {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw PlannerError.message("Missing demo bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { throw PlannerError.message("Missing demo image") }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        for observation in request.results ?? [] {
            let box = observation.boundingBox
            if region == .toolbar && (1 - box.midY) * view.bounds.height > 58 { continue }
            if region == .sidebar && box.midX > 0.18 { continue }
            if (region == .main || region == .taskGroups) && !(0.2...(checkingPlanner?.showRail == true ? 0.74 : 1)).contains(box.midX) { continue }
            if region == .taskGroups && 1 - box.midY < 0.31 { continue }
            if region == .launcherResults && 1 - box.midY < 0.34 { continue }
            guard let candidate = observation.topCandidates(1).first else { continue }
            let label = candidate.string
            // Vision occasionally reads a row’s checkbox as punctuation before its title.
            let rowTitleMatches = label.hasSuffix(title) && label.count - title.count <= 3
            if exact ? rowTitleMatches : label.localizedCaseInsensitiveContains(title) {
                if let range = label.range(of: title, options: .caseInsensitive),
                   let matched = try? candidate.boundingBox(for: range)?.boundingBox {
                    let x = leadingOffset.map { matched.minX + $0 / view.bounds.width } ?? matched.midX
                    return CGPoint(x: x, y: 1 - matched.midY)
                }
                return CGPoint(x: box.midX, y: 1 - box.midY)
            }
        }
        throw PlannerError.message("Could not find visible text “" + title + "” in the demo window. Recognized: " + (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | "))
    }
    private static weak var checkingPlanner: Planner?
    private static var started = false
    static func ensureDemoWindow() {
        let arguments = CommandLine.arguments
        guard arguments.contains("--demo"), arguments.contains("--window-check") else { return }
        Task {
            // A second copy may launch without a window while the installed app is running.
            try? await Task.sleep(for: .seconds(2))
            guard !started else { return }
            let reopen = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEReopenApplication,
                                               targetDescriptor: .currentProcess(), returnID: -1, transactionID: 0)
            _ = try? reopen.sendEvent(options: [.noReply, .neverInteract], timeout: 3)
            try? await Task.sleep(for: .seconds(10))
            if !started {
                FileHandle.standardError.write(Data("Demo window did not open.\n".utf8))
                exit(1)
            }
        }
    }

    static func runIfRequested(planner: Planner, reopen: @escaping () -> Void) {
        guard !started, planner.demo, let index = CommandLine.arguments.firstIndex(of:"--window-check"),
              CommandLine.arguments.indices.contains(index + 1) else { return }
        started = true
        checkingPlanner = planner
        let output = URL(fileURLWithPath:CommandLine.arguments[index + 1])
        Task {
            try? await Task.sleep(for:.seconds(1))
            guard let window = NSApp.windows.first(where: { $0.title == "LifeOS" }), let view = window.contentView else {
                FileHandle.standardError.write(Data("Missing planner window\n".utf8)); exit(1)
            }
            do {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
                window.setContentSize(NSSize(width: 1180, height: 595))
                if !CommandLine.arguments.contains("--task-detail-only") {
                    try await checkPlanningWorkspace()
                    if CommandLine.arguments.contains("--planning-only") { print("Planning window checks passed."); exit(0) }
                }
                if !CommandLine.arguments.contains("--task-detail-only") {
                    let rail = planner.rail
                    let wasOpen = planner.showRail
                    planner.navigate(.notes)
                    planner.search = "launch"
                    planner.saveView(name: "Launch notes")
                    let collection = Item(kind: .collection, title: "Reading list")
                    guard planner.save(collection, original: nil, destination: nil, selectSaved: false) else {
                        throw PlannerError.message("Could not prepare demo collection")
                    }
                    let pages: [Page] = [.today, .tasks, .upcoming, .calendar, .habits, .notes, .inbox, .events,
                                         .trainingNutrition, .collections, .favorites, .analytics, .trash]
                    let folderPages = planner.folderNames.prefix(1).map(Page.folder)
                    let tagPages = planner.tagNames.prefix(1).map(Page.tag)
                    let collectionPages = planner.active.filter { $0.kind == .collection }.prefix(1).map { Page.collection($0.id) }
                    let savedPages = planner.savedViews.prefix(1).map { Page.saved($0.id) }
                    for page in pages + folderPages + tagPages + collectionPages + savedPages {
                        planner.navigate(page)
                        try await Task.sleep(for: .milliseconds(170))
                        try capture(view, as: "page-" + page.label.replacingOccurrences(of: "/", with: "-"))
                    }
                    planner.navigate(.today)
                    planner.openRail(.assistant)
                    let priorMessages = planner.chat.messages
                    planner.chat.messages = [
                        ChatMessage(isUser: true, text: "Plan my week"),
                        ChatMessage(isUser: false, text: "# Your week\n\n- **Focus** on Chapter 1.\n\n| Day | Habit | Task |\n|---|---|---|\n| Sunday | Evening walk | Read Chapter 1 |")
                    ]
                    try await Task.sleep(for: .milliseconds(300))
                    try capture(view, as: "assistant-week-plan")
                    planner.chat.messages = priorMessages
                    planner.rail = rail
                    planner.showRail = wasOpen
                    if CommandLine.arguments.contains("--pages-only") { print("Page checks passed."); exit(0) }
                }
                if CommandLine.arguments.contains("--task-detail-only") {
                    try await checkTaskDetail()
                    print("Task detail checks passed.")
                    exit(0)
                }
                // Re-create the reported empty Today with a dated task, using only this demo's records.
                let initialAgenda = planner.visible
                for item in initialAgenda { guard planner.remove(item) else { throw PlannerError.message("Could not prepare the demo agenda") } }
                let future = Calendar.current.date(byAdding: .month, value: 2, to: .now)!
                let deadline = Calendar.current.date(bySettingHour: 14, minute: 45, second: 0, of: future)!
                let older = Item(kind: .task, title: "Earlier deadline", date: Calendar.current.date(byAdding: .day, value: 7, to: .now), created: .distantPast)
                guard planner.save(older, original: nil, destination: nil, selectSaved: false) else { throw PlannerError.message("Could not seed the earlier deadline") }
                let chapter = Item(kind: .task, title: "Finish LeetDesign chapter 1", date: deadline, priority: 5, tags: ["Learning"])
                guard planner.save(chapter, original: nil, destination: nil, selectSaved: false), planner.visible.isEmpty else { throw PlannerError.message("Could not seed the future task") }
                try await Task.sleep(for: .milliseconds(400))
                _ = try textPoint(chapter.title, in: view, region: .main)
                try capture(view, as: "today-future-task")
                try await clickText("Plan for today", in: view, region: .main)
                guard let planned = planner.visible.first(where: { $0.id == chapter.id }),
                      planned.plannedDay == Item.dayKey(.now), planned.date == deadline else { throw PlannerError.message("Planning from Today changed the task deadline or hid the task") }
                _ = try textPoint(chapter.title, in: view, region: .main)
                try capture(view, as: "today-planned-task")
                _ = planner.remove(planned)
                guard let savedOlder = planner.storedRecord(id: older.id), planner.remove(savedOlder) else {
                    throw PlannerError.message("Could not remove the earlier demo deadline")
                }
                for item in initialAgenda {
                    guard let hidden = planner.storedRecord(id: item.id), planner.remove(hidden) else { throw PlannerError.message("Could not restore the demo agenda") }
                }
                print("A task due two months from now appeared on empty Today and kept its 2:45 PM deadline when planned.")
                let disposable = Item(kind: .note, title: "Undo smoke check")
                guard planner.save(disposable, original: nil, destination: nil) else { throw PlannerError.message("Could not seed undo check") }
                try await Task.sleep(for: .milliseconds(400))
                try undoFromMenu()
                try await Task.sleep(for: .milliseconds(400))
                guard planner.storedRecord(id: disposable.id)?.deleted == true else { throw PlannerError.message("Planner menu Undo did not move the new note to Trash.") }
                for (name, ingredient, days) in [("Baby spinach", "Spinach", 1), ("Eggs", "Eggs", 6), ("Rolled oats", "Oats", 45)] {
                    let date = Calendar.current.date(byAdding:.day, value:days, to:.now)!
                    let label: [String: Double]? = ingredient == "Spinach" ? ["proteins": 3, "calcium": 100] : nil
                    try planner.saveNutrition(Item(kind:.note,title:name,grocery:PantryBatch(ingredient:ingredient, location:ingredient == "Oats" ? "Pantry" : "Fridge", packageDate:FoodDate.key(date), dateLabel:"Best before", nutrientsPerHundred:label)))
                }
                // Exercise the same path as a user: sidebar, task field, Return, then Today.
                let taskWindow = try content(of: window)
                try await clickText("Tasks", in: taskWindow, region: .sidebar)
                try await Task.sleep(for: .milliseconds(250))
                try click(taskWindow, at: textPoint("Today", in: taskWindow, region: .taskGroups, exact: true))
                try await Task.sleep(for: .milliseconds(200))
                try await clickText("Add a task for today", in: taskWindow, region: .main)
                try await Task.sleep(for: .milliseconds(150))
                try enter("Mail the signed form", in: taskWindow)
                try await Task.sleep(for: .milliseconds(150))
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) { window.sendEvent(event) }
                try await Task.sleep(for: .milliseconds(300))
                guard let immediate = planner.visible.first(where: { $0.title == "Mail the signed form" }), immediate.allDay else {
                    throw PlannerError.message("Task was not present immediately after Return")
                }
                _ = try textPoint("Mail the signed form", in: taskWindow, region: .main, exact: true)
                try capture(view, as: "tasks-after-add")
                try await clickText("Today", in: taskWindow, region: .sidebar)
                try await Task.sleep(for: .milliseconds(280))
                _ = try textPoint("Mail the signed form", in: taskWindow, region: .main, exact: true)
                try capture(view, as: "today-after-add")
                try await clickText("Tasks", in: taskWindow, region: .sidebar)
                try await Task.sleep(for: .milliseconds(250))
                try await clickText("Schedule", in: taskWindow, region: .main)
                try await captureSheet("task-editor")
                let scheduledTask = try frontSheet()
                try enter("Call the studio", in: scheduledTask)
                try await clickText("Tomorrow", in: scheduledTask)
                try await clickText("Add time", in: scheduledTask)
                try await Task.sleep(for: .milliseconds(200))
                try capture(scheduledTask, as: "task-with-time")
                try await clickText("Create task", in: scheduledTask)
                try await Task.sleep(for: .milliseconds(380))
                guard let timed = planner.visible.first(where: { $0.title == "Call the studio" }), let due = timed.date,
                      Calendar.current.isDateInTomorrow(due), !timed.allDay else { throw PlannerError.message("Tomorrow and time did not persist from the task editor") }
                _ = try textPoint("Call the studio", in: taskWindow, region: .main, exact: true)
                // Isolate the dated row so the click cannot hit the same action on an Inbox task.
                planner.search = timed.title
                try await Task.sleep(for: .milliseconds(500))
                guard planner.visible.map(\.id) == [timed.id] else { throw PlannerError.message("Dated task filter did not isolate the task") }
                try capture(taskWindow, as: "dated-task-card")
                try await clickText("Plan for today", in: taskWindow, region: .main)
                try await Task.sleep(for: .milliseconds(600))
                guard let moved = planner.storedRecord(id: timed.id), moved.plannedDay == Item.dayKey(.now),
                      moved.date == due, !moved.allDay else {
                    try capture(taskWindow, as: "dated-task-error")
                    throw PlannerError.message("Task card did not plan the dated task. Planned rows: " + planner.active.filter { $0.plannedDay == Item.dayKey(.now) }.map(\.title).joined(separator: ", "))
                }
                planner.search = ""
                guard planner.undoEdit() else { throw PlannerError.message("Could not undo planning a task") }
                guard planner.remove(immediate), let restored = planner.storedRecord(id: timed.id), planner.remove(restored) else {
                    throw PlannerError.message(planner.message ?? "Could not remove the disposable tasks")
                }
                planner.navigate(.today)
                try await Task.sleep(for: .milliseconds(300))
                try await clickText("Pomodoro", in: view, region: .main)
                try await Task.sleep(for: .milliseconds(550))
                let timerPanel = try visiblePanel(containing: "Start")
                try capture(timerPanel, as: "pomodoro")
                try await clickText("Start", in: timerPanel)
                guard planner.focus.log.session?.deadline != nil else { throw PlannerError.message("Pomodoro did not start") }
                try await clickText("Pause", in: timerPanel)
                guard planner.focus.log.session?.deadline == nil else { throw PlannerError.message("Pomodoro did not pause") }
                try await clickText("Resume", in: timerPanel)
                guard planner.focus.log.session?.deadline != nil else { throw PlannerError.message("Pomodoro did not resume") }
                try await clickText("End focus", in: timerPanel)
                guard planner.focus.log.session == nil else { throw PlannerError.message("Pomodoro did not end") }
                try click(view, at: CGPoint(x: 0.35, y: 0.16))
                try await Task.sleep(for: .milliseconds(250))
                print("Started, paused, resumed, and ended a Pomodoro from Today.")
                print("Verified the saved task row in Tasks and Today, and scheduled a timed task for tomorrow through the editor.")
                for (name,page) in [("today",Page.today),("calendar",.calendar),("tasks",.tasks),("training-nutrition",.trainingNutrition)] {
                    planner.navigate(page); try await Task.sleep(for:.milliseconds(450))
                    try capture(view.superview ?? view, as:name)
                    if page == .tasks {
                        if let example = planner.visible.first(where: { $0.priority > 0 && !$0.completed }) {
                            planner.select(example.id)
                            try await Task.sleep(for: .milliseconds(350))
                            try capture(view, as: "task-inspector")
                            planner.layout = .board
                            try await Task.sleep(for: .milliseconds(350))
                            try capture(view, as: "task-board")
                            planner.layout = .list
                            planner.closeDetails()
                        }
                    }
                }
                let cal = Calendar.current
                let tomorrow = cal.date(byAdding: .day, value: 1, to: Date.now)!
                let start = cal.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow)!
                planner.new(.event, title: "Project kickoff", date: start)
                try await captureSheet("new-event")
                try press("Create event")
                try await Task.sleep(for: .milliseconds(500))
                guard let created = planner.active.first(where: { $0.title == "Project kickoff" && $0.date == start && $0.kind == .event }) else {
                    throw PlannerError.message("Event creation failed")
                }
                planner.edit(created)
                try await captureSheet("edit-event")
                try press("All day")
                try await Task.sleep(for: .milliseconds(250))
                try press("Save changes")
                try await Task.sleep(for: .milliseconds(500))
                guard let updated = planner.storedRecord(id: created.id), updated.allDay,
                      updated.date == cal.startOfDay(for: start),
                      updated.end == cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: start)) else {
                    throw PlannerError.message("All-day event edit failed")
                }
                planner.upcomingBoard = false
                planner.navigate(.upcoming)
                try await Task.sleep(for: .milliseconds(450))
                try capture(view.superview ?? view, as: "upcoming-agenda")
                planner.upcomingBoard = true
                window.setContentSize(NSSize(width: 1440, height: 810))
                try await Task.sleep(for: .milliseconds(400))
                try capture(view.superview ?? view, as: "upcoming-board")
                planner.upcomingBoard = false
                window.setContentSize(NSSize(width: 1180, height: 595))
                if let habit = planner.active.first(where: { $0.kind == .habit }) { planner.remove(habit) }
                planner.navigate(.habits)
                try await Task.sleep(for: .milliseconds(400))
                try capture(view.superview ?? view, as: "habits-empty")
                try clickControl("empty-create", in: content(of: window), label: "New habit")
                try await captureSheet("new-habit")
                guard planner.editor?.item.kind == .habit else { throw PlannerError.message("Habits empty-state Add opened the wrong editor") }
                try enter("Read ten pages", in: frontSheet())
                try press("Create habit")
                try await Task.sleep(for: .milliseconds(500))
                guard let habit = planner.active.first(where: { $0.title == "Read ten pages" && $0.kind == .habit }), habit.repeatRule == .daily else {
                    throw PlannerError.message("New habit failed to save through the UI")
                }
                try clickControl("page-create", in: content(of: window), fallback: CGPoint(x: planner.showRail ? 0.704 : 0.958, y: 0.158))
                try await Task.sleep(for: .milliseconds(400))
                guard planner.editor?.item.kind == .habit else { throw PlannerError.message("Habits toolbar Add opened the wrong editor") }
                planner.editor = nil
                try await Task.sleep(for: .milliseconds(400))
                planner.capture = true
                try await captureSheet("habits-quick-add")
                try enter("Walk after lunch #Health", in: frontSheet())
                try await clickText("Walk after lunch", in: frontSheet(), region: .launcherResults)
                try await Task.sleep(for: .milliseconds(650))
                guard planner.editor?.item.kind == .habit, planner.editor?.item.tags == ["Health"] else { throw PlannerError.message("Quick Add did not hand off the habit draft") }
                planner.editor = nil
                try await Task.sleep(for: .milliseconds(350))
                planner.navigate(.trainingNutrition)
                for tab in NutritionTab.allCases {
                    planner.nutritionTab = tab
                    try await Task.sleep(for: .milliseconds(250))
                    planner.createOnPage()
                    try await captureSheet("nutrition-" + tab.rawValue.lowercased())
                    let sheet = try frontSheet()
                    try clickControl("sheet-close", in: sheet, fallback: CGPoint(x: 1 - 34 / sheet.bounds.width, y: 35 / sheet.bounds.height))
                    try await Task.sleep(for: .milliseconds(400))
                    guard window.attachedSheet == nil else { throw PlannerError.message("Could not close " + tab.addLabel) }
                }
                planner.nutritionTab = .pantry
                try await Task.sleep(for: .milliseconds(400))
                let pantryView = try content(of: window)
                try capture(pantryView, as: "pantry-portion-shortcut")
                guard let spinach = planner.nutritionRecords.first(where: { $0.title == "Baby spinach" && $0.grocery != nil }) else { throw PlannerError.message("Missing demo pantry batch") }
                try clickControl("pantry-log-" + spinach.id.uuidString, in: pantryView, fallback: CGPoint(x: planner.showRail ? 0.678 : 0.935, y: 0.476))
                try await captureSheet("pantry-log-portion")
                let portionSheet = try frontSheet()
                let amountLabel = try textPoint("Amount eaten", in: portionSheet, region: .whole)
                try clickControl("portion-amount", in: portionSheet, fallback: CGPoint(x: amountLabel.x + 73 / portionSheet.bounds.width, y: amountLabel.y))
                try await Task.sleep(for: .milliseconds(160))
                guard let quantityEditor = portionSheet.window?.firstResponder as? NSTextView, quantityEditor.string == "100" else {
                    throw PlannerError.message("The pantry label did not prefill a 100 g portion.")
                }
                quantityEditor.selectAll(nil)
                try enter("30", in: portionSheet)
                try await clickText("Save food", in: portionSheet)
                try await Task.sleep(for: .milliseconds(450))
                let savedFoods = try planner.workspace?.read() ?? []
                guard window.attachedSheet == nil,
                      let spinach = savedFoods.first(where: { $0.grocery != nil && $0.title == "Baby spinach" }),
                      let portion = savedFoods.compactMap(\.foodEntry).first(where: { $0.pantryBatchID == spinach.id }),
                      portion.quantity == 30, portion.basis == .grams, portion.nutrients["calcium"] == 100 else {
                    throw PlannerError.message("Saving a 30 g portion from Pantry failed.")
                }
                print("Logged a 30 g portion with its calcium label from the pantry row.")
                planner.importing = true
                try await captureSheet("import")
                planner.importing = false
                try await Task.sleep(for: .milliseconds(350))
                planner.settingsTab = "Apple & iCloud"
                planner.connections = true
                try await captureSheet("settings-apple")
                for section in ["Connections", "Assistant", "Focus", "Appearance"] {
                    try clickControl("settings-tab-" + section.lowercased(), in: frontSheet(), label: section)
                    if section == "Assistant" { planner.defaults.set(Provider.claude.rawValue, forKey: "ai.provider") }
                    try await captureSheet("settings-" + section.lowercased())
                    guard planner.settingsTab == section else { throw PlannerError.message("Settings could not switch to " + section) }
                }
                planner.connections = false
                try await Task.sleep(for: .milliseconds(400))
                let draft = planner.resumeDraft(for: "Work")
                let linked = planner.active.first { $0.kind == .task && $0.folder == "Work" && !$0.completed }
                try planner.saveResume(draft, text:"Start with Anna’s feedback on the prototype.", links:[linked?.id].compactMap { $0 }, addresses:"")
                planner.navigate(.folder("Work"))
                try await Task.sleep(for:.milliseconds(350))
                try capture(view, as:"project-next-step")
                let menu = NSHostingView(rootView: MenuBarPlanner(initiallyChoosing:true, showMain:{}).environmentObject(planner).background(Color(nsColor:.windowBackgroundColor)))
                let preview = NSWindow(contentRect:NSRect(origin:.zero, size:menu.fittingSize), styleMask:[.borderless], backing:.buffered, defer:false)
                preview.contentView = menu
                preview.orderFront(nil)
                try await Task.sleep(for:.milliseconds(450))
                try capture(menu, as:"time-budget")
                if let linked { planner.focus.start(linked) }
                try await Task.sleep(for: .milliseconds(100))
                preview.setContentSize(menu.fittingSize)
                try await Task.sleep(for: .milliseconds(250))
                try capture(menu, as:"menu-bar-focus")
                let agendaMenu = NSHostingView(rootView: MenuBarPlanner(initiallyChoosing:false, showMain:{}).environmentObject(planner))
                preview.contentView = agendaMenu
                preview.setContentSize(agendaMenu.fittingSize)
                try await Task.sleep(for: .milliseconds(200))
                try capture(agendaMenu, as: "menu-agenda-active")
                planner.focus.togglePause()
                guard planner.focus.log.session?.deadline == nil else { throw PlannerError.message("Pause failed") }
                planner.focus.togglePause()
                planner.focus.end()
                preview.setContentSize(agendaMenu.fittingSize)
                try await Task.sleep(for: .milliseconds(300))
                try capture(agendaMenu, as: "menu-agenda")
                preview.orderOut(nil)
                @MainActor func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
                @MainActor func menuBarButton() throws -> NSStatusBarButton {
                    let statusViews = NSApp.windows.filter { String(describing: type(of: $0)) == "NSStatusBarWindow" }.compactMap(\.contentView).flatMap(descendants)
                    guard let button = statusViews.compactMap({ $0 as? NSStatusBarButton }).first(where: { $0.accessibilityIdentifier() == "lifeos-menu-bar" }) else {
                        throw PlannerError.message("Missing LifeOS menu bar item")
                    }
                    return button
                }
                let statusButton = try menuBarButton()
                let before = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
                statusButton.performClick(nil)
                try await Task.sleep(for: .milliseconds(500))
                guard let panel = NSApp.windows.first(where: { $0.isVisible && !before.contains(ObjectIdentifier($0)) && abs($0.frame.width - 354) < 65 }),
                      let menuView = panel.contentView else { throw PlannerError.message("The LifeOS status button did not open the menu.") }
                try capture(menuView, as: "native-menu")
                try click(menuView, at: CGPoint(x: 0.35, y: 1 - 50 / menuView.bounds.height))
                try await Task.sleep(for: .milliseconds(180))
                try enter("Pick up apples #Home", in: menuView)
                try await Task.sleep(for: .milliseconds(220))
                if let submit = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                    panel.sendEvent(submit)
                }
                try await Task.sleep(for: .milliseconds(350))
                guard let added = planner.active.first(where: { $0.title == "Pick up apples" }), added.tags == ["Home"], added.allDay, planner.editor == nil else {
                    try capture(menuView, as: "menu-input-error")
                    throw PlannerError.message("Menu bar input did not save the task")
                }
                try capture(menuView, as: "menu-saved")
                statusButton.performClick(nil)
                print("Opened the native status item and saved a tagged task with Return.")
                try await Task.sleep(for: .milliseconds(300))
                window.makeKeyAndOrderFront(nil)
                planner.navigate(.today)
                planner.capture = true
                try await captureSheet("quick-add")
                try enter("new event tomorrow at 10:00 Design review #Work", in: frontSheet())
                try await Task.sleep(for: .milliseconds(250))
                try capture(frontSheet(), as: "launcher-preview")
                try await clickText("Design review", in: frontSheet(), region: .launcherResults)
                try await Task.sleep(for: .milliseconds(500))
                guard let preview = planner.editor?.item, preview.kind == .event, preview.title == "Design review",
                      preview.tags == ["Work"], let day = preview.date, Calendar.current.isDateInTomorrow(day),
                      Calendar.current.component(.hour, from: day) == 10 else { throw PlannerError.message("The launcher preview did not open the matching event") }
                planner.editor = nil
                planner.capture = false
                try await Task.sleep(for: .milliseconds(380))
                planner.navigate(.upcoming)
                planner.openRail(.inbox)
                try await Task.sleep(for: .milliseconds(350))
                let main = try content(of: window)
                try click(main, at: CGPoint(x: 0.84, y: 0.216))
                try await Task.sleep(for: .milliseconds(200))
                try enter("Book studio on Friday at 3:15 pm #Music", in: main)
                try await Task.sleep(for: .milliseconds(200))
                if let submit = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) { window.sendEvent(submit) }
                try await Task.sleep(for: .milliseconds(300))
                guard let booking = planner.active.first(where: { $0.title == "Book studio" }), planner.isInInbox(booking), booking.tags == ["Music"],
                      let bookingDate = booking.date, Calendar.current.component(.hour, from: bookingDate) == 15 else { throw PlannerError.message("Inbox capture lost the task, date, or tag") }
                planner.select(booking.id)
                try await Task.sleep(for: .milliseconds(250))
                try click(main, at: CGPoint(x: 0.966, y: 0.157))
                try await Task.sleep(for: .milliseconds(250))
                guard planner.rail == .inbox, planner.selection == nil else { throw PlannerError.message("Close details did not return to the originating Inbox") }
                planner.navigate(.habits)
                try await Task.sleep(for: .milliseconds(350))
                if let newItem = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45) {
                    guard NSApp.mainMenu?.performKeyEquivalent(with: newItem) == true else { throw PlannerError.message("The New keyboard shortcut was unavailable") }
                }
                try await Task.sleep(for: .milliseconds(450))
                guard planner.editor?.item.kind == .habit, window.attachedSheet != nil else { throw PlannerError.message("Command-N did not open a habit") }
                planner.editor = nil
                try await Task.sleep(for: .milliseconds(350))
                print("Saved a dated Inbox task with Return, returned to Inbox from details, and opened a habit with Command-N.")
                let note = Item(kind: .note, title: "Launch checklist", body: "- [ ] Check in with Anna about the things we need before launch.")
                guard planner.save(note, original: nil, destination: nil), let saved = planner.storedRecord(id: note.id) else { throw PlannerError.message("Missing demo note") }
                planner.edit(saved)
                try await Task.sleep(for: .milliseconds(550))
                try capture(try frontSheet(), as: "note-editor")
                try press("Rewrite line")
                try await Task.sleep(for: .milliseconds(500))
                try press("Generate")
                try await Task.sleep(for: .milliseconds(150))
                try capture(frontSheet(), as: "note-rewrite")
                try press("Discard")
                try await Task.sleep(for: .milliseconds(500))
                try press("Rewrite line")
                try await Task.sleep(for: .milliseconds(450))
                try press("Generate")
                try await Task.sleep(for: .milliseconds(150))
                try press("Accept rewrite")
                try await Task.sleep(for: .milliseconds(450))
                try press("Save")
                try await Task.sleep(for: .milliseconds(450))
                guard try planner.workspace?.read().first(where: { $0.id == note.id })?.body == "- [ ] Confirm the launch checklist with Anna." else { throw PlannerError.message("Accepted rewrite did not persist") }
                planner.edit(try reloadedNote(note.id))
                try await Task.sleep(for: .milliseconds(550))
                try press("Summarize")
                try await Task.sleep(for: .milliseconds(450))
                try press("Generate")
                try await Task.sleep(for: .milliseconds(200))
                try press("Insert summary")
                try await Task.sleep(for: .milliseconds(450))
                try press("Save")
                try await Task.sleep(for: .milliseconds(450))
                guard try reloadedNote(note.id).body.contains("## Summary\nConfirm the launch checklist with Anna.") else {
                    throw PlannerError.message("Summary did not persist")
                }
                planner.reviewing = true
                try await captureSheet("daily-review")
                guard let reviewed = planner.reviewItems(on: planner.day).first else { throw PlannerError.message("Missing daily review item") }
                try clickControl("review-inbox-" + reviewed.id.uuidString, in: frontSheet(), label: "Leave in Inbox")
                try await Task.sleep(for: .milliseconds(300))
                guard let triaged = planner.storedRecord(id: reviewed.id), triaged.inboxOverride == true, triaged.date == reviewed.date,
                      !planner.reviewItems(on: planner.day).contains(where: { $0.id == reviewed.id }) else { throw PlannerError.message("Daily review did not keep the task and its due date in Inbox") }
                planner.reviewing = false
                try await Task.sleep(for:.milliseconds(450))
                guard let task = planner.active.first(where:{ $0.kind == .task && $0.date == nil }) else { throw PlannerError.message("Missing demo task.") }
                let bookingDay = Calendar.current.date(byAdding: .day, value: 2, to: .now)!
                planner.scheduling = ScheduleRequest(taskID:task.id, suggestedStart: bookingDay)
                try await captureSheet("find-time")
                guard let opening = FreeTime.slots(on: bookingDay, minutes: 45, now: .now, deadline: nil, events: planner.active, excluding: nil)
                    .first(where: { Calendar.current.component(.hour, from: $0.start) >= 8 }) else { throw PlannerError.message("Missing demo time slot") }
                let slotLabel = opening.start.formatted(date: .omitted, time: .shortened)
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                try clickControl("find-time-first-slot", in: frontSheet(), label: slotLabel)
                try await Task.sleep(for: .milliseconds(600))
                guard window.attachedSheet == nil, let block = planner.upcomingBlock(for: task.id), block.links.contains(task.id),
                      planner.storedRecord(id: task.id)?.date == task.date else { throw PlannerError.message("Picking a calendar slot did not book a linked work block") }
                try undoFromMenu()
                try await Task.sleep(for: .milliseconds(250))
                guard planner.upcomingBlock(for: task.id) == nil, planner.storedRecord(id: block.id)?.deleted == true else {
                    try capture(main, as: "undo-booking-error")
                    let stored = planner.storedRecord(id: block.id)
                    throw PlannerError.message("Undo did not remove the booked block. Stored deleted=\(String(describing: stored?.deleted)), hasUndo=\(planner.canUndoEdit), message=\(planner.message ?? "none")")
                }
                print("Triaged a task from Daily review, booked a linked work block, and undid the booking from the main menu.")
                planner.focus.start(task)
                window.performClose(nil)
                try await Task.sleep(for: .milliseconds(1100))
                guard !window.isVisible, planner.focus.log.session?.taskID == task.id else {
                    throw PlannerError.message("Closing the main window interrupted the timer")
                }
                reopen()
                for _ in 0..<12 {
                    if NSApp.windows.contains(where: { $0.title == "LifeOS" && $0.isVisible }) && planner.focus.countdown != "25:00" { break }
                    try await Task.sleep(for: .milliseconds(250))
                }
                guard NSApp.windows.contains(where: { $0.title == "LifeOS" && $0.isVisible }),
                      planner.focus.countdown != "25:00" else { throw PlannerError.message("Timer did not continue through reopen") }
                planner.focus.end()
                guard (planner.focus.log.seconds[task.id] ?? 0) > 0 else { throw PlannerError.message("Missing focus time after reopening") }
                try await checkTaskDetail()

                @MainActor func checkPlanningWorkspace() async throws {
                    guard planner.rail == .queue && planner.showRail else { throw PlannerError.message("Today opened without its task queue") }
                    for appearance in ["Woday", "Dark"] {
                        planner.defaults.set(appearance, forKey: "appearance")
                        for (size, width) in [("default", 1180), ("compact", 770)] {
                            window.setContentSize(NSSize(width: width, height: width == 770 ? 535 : 595))
                            try await Task.sleep(for: .milliseconds(320))
                            if size == "compact" {
                                guard !planner.showRail else { throw PlannerError.message("Compact timeline lost its working width") }
                                try clickControl("queue-toolbar", in: view, fallback: CGPoint(x: 0.97, y: 0.05))
                                try await Task.sleep(for: .milliseconds(200))
                            }
                            _ = try textPoint("Task queue", in: view, region: .whole)
                            try capture(view, as: "planning-" + size + "-" + appearance.lowercased())
                        }
                        window.setContentSize(NSSize(width: 1180, height: 595))
                        try await Task.sleep(for: .milliseconds(180))
                    }
                    planner.defaults.set("Woday", forKey: "appearance")
                    let fixture = Item(kind: .task, title: "Book planning session", estimatedMinutes: 10)
                    guard planner.save(fixture, original: nil, destination: nil, selectSaved: false) else { throw PlannerError.message("Could not create queue task") }
                    let tomorrow = Calendar.current.startOfDay(for: Date.now.addingTimeInterval(86400))
                    planner.day = tomorrow
                    try await Task.sleep(for: .milliseconds(350))
                    try await clickText(fixture.title, in: view)
                    guard planner.selected?.id == fixture.id && planner.rail == .details else { throw PlannerError.message("Queue selection did not open details") }
                    planner.closeDetails()
                    try await Task.sleep(for: .milliseconds(240))
                    guard planner.rail == .queue && planner.showRail else { throw PlannerError.message("Details did not return to queue") }
                    try await clickText("Capture a task", in: view)
                    try await Task.sleep(for: .milliseconds(150))
                    func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) {
                        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                            if let menu = NSApp.mainMenu?.items.first(where: { $0.title.contains("Planner") })?.submenu {
                                menu.delegate?.menuNeedsUpdate?(menu)
                                menu.update()
                            }
                            if !modifiers.contains(.command) || NSApp.mainMenu?.performKeyEquivalent(with: event) != true {
                                window.sendEvent(event)
                            }
                        }
                    }
                    key(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125, modifiers: [.function, .numericPad])
                    try await Task.sleep(for: .milliseconds(140))
                    key("\r", code: 36, modifiers: .command)
                    try await Task.sleep(for: .milliseconds(400))
                    if planner.scheduling == nil {
                        try capture(view, as: "queue-shortcut-error")
                        let menu = NSApp.mainMenu?.items.first(where: { $0.title.contains("Planner") })?.submenu
                        let command = menu?.items.first(where: { $0.title.contains("Find time") })
                        throw PlannerError.message("Queue shortcut failed: rail=\(planner.rail), visible=\(planner.showRail), candidate=\(planner.keyboardSchedulingTask?.title ?? "none"), command=\(String(describing: command)), enabled=\(command?.isEnabled ?? false), responder=\(String(describing: window.firstResponder)).")
                    }
                    try await captureSheet("queue-keyboard-find-time")
                    guard planner.scheduling != nil else { throw PlannerError.message("Keyboard scheduling did not open Find time") }
                    planner.scheduling = nil
                    try await Task.sleep(for: .milliseconds(220))
                    let start = Calendar.current.date(bySettingHour: 10, minute: 15, second: 0, of: tomorrow)!
                    await planner.dropOnCalendar(fixture, at: start, month: false)
                    try await Task.sleep(for: .milliseconds(250))
                    guard let block = planner.bookingReceipt, block.workBlockFor == fixture.id else { throw PlannerError.message("Dropped task did not book") }
                    _ = try textPoint("Undo", in: view, region: .main)
                    try capture(view, as: "planning-booked")
                    try await clickText("Undo", in: view, region: .main)
                    guard planner.upcomingBlock(for: fixture.id) == nil else { throw PlannerError.message("Booking Undo left a work block") }
                    guard let saved = planner.storedRecord(id: fixture.id), planner.remove(saved) else {
                        throw PlannerError.message(planner.message ?? "Could not clean up the queue fixture")
                    }
                    planner.day = .now
                }

                @MainActor func checkTaskDetail() async throws {
                    guard let workspace = NSApp.windows.first(where: { $0.title == "LifeOS" && $0.isVisible }),
                          let main = workspace.contentView,
                          let deadline = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 28, hour: 14, minute: 45))
                    else { throw PlannerError.message("Missing task detail fixture window or date") }
                    workspace.setContentSize(NSSize(width: 1180, height: 595))
                    planner.navigate(.tasks)
                    planner.openRail(.assistant)
                    let chapter = Item(kind: .task, title: "LeetDesign, finish chapter 1", date: deadline,
                                       priority: 5, estimatedMinutes: 120, plannedDay: Item.dayKey(.now))
                    guard planner.save(chapter, original: nil, destination: nil, selectSaved: false) else {
                        throw PlannerError.message("Could not create the chapter task")
                    }
                    planner.search = chapter.title
                    try await Task.sleep(for: .milliseconds(500))
                    // Use a real mouse click in the checkbox, measured from the row title.
                    let checkbox = try textPoint("LeetDesign", in: main, region: .taskGroups, leadingOffset: -17)
                    try click(main, at: checkbox)
                    try await Task.sleep(for: .milliseconds(600))
                    guard planner.storedRecord(id: chapter.id)?.completed == true,
                          planner.selection == nil, planner.rail == .assistant else {
                        throw PlannerError.message("Clicking the task checkbox did not complete it in place")
                    }
                    let completionID = "item-row-completion-" + chapter.id.uuidString
                    // The group's header remains visible when its task is collapsed.
                    try await clickText("Completed", in: main, region: .taskGroups, exact: true)
                    try await Task.sleep(for: .milliseconds(400))
                    try capture(main, as: "task-completed-expanded")
                    // The row has moved to a new group. Resolve its current on-screen hit target.
                    let reopenedCheckbox = try controlCenter(completionID, in: main) ??
                        textPoint("LeetDesign", in: main, region: .taskGroups, leadingOffset: -17)
                    try click(main, at: reopenedCheckbox)
                    try await Task.sleep(for: .milliseconds(600))
                    guard planner.storedRecord(id: chapter.id)?.completed == false,
                          planner.selection == nil, planner.rail == .assistant else {
                        try capture(main, as: "task-reopen-error")
                        let stored = planner.storedRecord(id: chapter.id)
                        let visible = planner.visible.first { $0.id == chapter.id }
                        throw PlannerError.message("Reopen failed (stored \(String(describing: stored?.completed)), visible \(String(describing: visible?.completed)), rail \(planner.rail), selection \(String(describing: planner.selection)), message \(planner.message ?? "none")).")
                    }
                    try await clickText("LeetDesign", in: main, region: .taskGroups)
                    try await Task.sleep(for: .milliseconds(550))
                    guard planner.rail == .details, planner.selected?.id == chapter.id else {
                        throw PlannerError.message("Clicking the task title did not open its inspector")
                    }

                    // Host the actual detail rail at its supported widths without sizing the desktop.
                    let inspectorWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 410, height: 630),
                                                   styleMask: [.titled], backing: .buffered, defer: false)
                    inspectorWindow.isReleasedWhenClosed = false
                    inspectorWindow.title = "Task detail check"
                    let rail = NSHostingView(rootView: RailView().modifier(PaperPanel()).background(shell)
                        .environmentObject(planner).defaultAppStorage(planner.defaults))
                    rail.sizingOptions = []
                    inspectorWindow.contentView = rail
                    inspectorWindow.center()
                    inspectorWindow.makeKeyAndOrderFront(nil)
                    defer { inspectorWindow.close(); workspace.makeKeyAndOrderFront(nil) }
                    for (name, width) in [("narrow", 238), ("wide", 410)] {
                        inspectorWindow.setContentSize(NSSize(width: width, height: 630))
                        try await Task.sleep(for: .milliseconds(350))
                        try capture(rail, as: "task-detail-" + name)
                        for label in ["Jan 28", "2027", "2:45", "2 hr", "Start Pomodoro", "Subtasks"] {
                            _ = try textPoint(label, in: rail, region: .whole)
                        }
                    }
                    let pinned = Item(kind: .task, title: "Draft outline")
                    guard planner.save(pinned, original: nil, destination: nil, selectSaved: false) else {
                        throw PlannerError.message("Could not create the manual top bar task")
                    }
                    let status = try menuBarButton()
                    @MainActor func verifyTaskBars(_ visibleTitle: String) throws {
                        guard status.title.localizedCaseInsensitiveContains(visibleTitle) else {
                            throw PlannerError.message("Missing \(visibleTitle) in menu bar title “\(status.title)”")
                        }
                        _ = try textPoint(visibleTitle, in: main, region: .toolbar)
                    }
                    @MainActor func clickInspectorPin() async throws {
                        // The icon is third from the right in the inspector's toolbar.
                        let fallback = CGPoint(x: 1 - 100 / rail.bounds.width, y: 34 / rail.bounds.height)
                        try clickControl("task-top-bar-toggle", in: rail, fallback: fallback)
                        try await Task.sleep(for: .milliseconds(250))
                    }
                    planner.select(pinned.id)
                    try await Task.sleep(for: .milliseconds(250))
                    try await clickInspectorPin()
                    try verifyTaskBars(pinned.title)
                    planner.select(chapter.id)
                    try await Task.sleep(for: .milliseconds(250))
                    try await clickText("Start Pomodoro", in: rail)
                    guard let session = planner.focus.log.session, session.taskID == chapter.id, session.deadline != nil else {
                        throw PlannerError.message("Starting focus in the task inspector did not start this task's timer")
                    }
                    try verifyTaskBars("LeetDesign")
                    try capture(main, as: "focused-task-toolbar")
                    try capture(status, as: "focused-task-menu-bar")
                    try await clickText("Pause", in: rail)
                    guard let paused = planner.focus.log.session, paused.taskID == chapter.id, paused.deadline == nil else {
                        throw PlannerError.message("The task inspector did not pause the timer")
                    }
                    try verifyTaskBars("LeetDesign")
                    try await clickText("End", in: rail)
                    guard planner.focus.log.session == nil else { throw PlannerError.message("The task inspector did not end the timer") }
                    try verifyTaskBars(pinned.title)
                    try await clickText("Add a subtask", in: rail)
                    try enter("Review chapter exercises", in: rail)
                    if let submit = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: inspectorWindow.windowNumber,
                                                      context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                        inspectorWindow.sendEvent(submit)
                    }
                    try await Task.sleep(for: .milliseconds(350))
                    guard let saved = planner.storedRecord(id: chapter.id),
                          saved.subtasks.contains(where: { $0.title == "Review chapter exercises" }),
                          saved.date == deadline, saved.estimatedMinutes == 120 else {
                        throw PlannerError.message("Adding a subtask did not preserve its parent deadline and estimate")
                    }
                    workspace.makeKeyAndOrderFront(nil)
                    try await clickText(pinned.title, in: main, region: .toolbar)
                    guard planner.selected?.id == pinned.id, planner.showRail, planner.rail == .details else {
                        throw PlannerError.message("Clicking the top bar task did not show its details")
                    }
                    inspectorWindow.makeKeyAndOrderFront(nil)
                    try await clickInspectorPin()
                    guard status.title.isEmpty,
                          (try? textPoint(pinned.title, in: main, region: .toolbar)) == nil else {
                        throw PlannerError.message("Unpinning did not clear both top bars")
                    }
                    print("Verified task row and inspector actions, manual pinning, timed and paused task titles in both top bars, and reopening the pinned task.")
                }

                // AppKit accessibility frames use screen coordinates. Resolve them locally, then
                // send a mouse event through the window so this checks its actual hit testing.
                @MainActor func controlCenter(_ identifier: String, in view: NSView) -> CGPoint? {
                    guard let window = view.window else { return nil }
                    var pending: [NSObject] = [view]
                    var seen = Set<ObjectIdentifier>()
                    while let element = pending.popLast() {
                        guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                        if element.responds(to: NSSelectorFromString("accessibilityIdentifier")),
                           element.value(forKey: "accessibilityIdentifier") as? String == identifier,
                           element.responds(to: NSSelectorFromString("accessibilityFrame")),
                           let frame = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue,
                           !frame.isEmpty {
                            let rect = view.convert(window.convertFromScreen(frame), from: nil)
                            guard view.bounds.contains(NSPoint(x: rect.midX, y: rect.midY)) else { continue }
                            return CGPoint(x: rect.midX / view.bounds.width,
                                           y: view.isFlipped ? rect.midY / view.bounds.height : 1 - rect.midY / view.bounds.height)
                        }
                        if element.responds(to: NSSelectorFromString("accessibilityChildren")),
                           let children = element.value(forKey: "accessibilityChildren") as? [NSObject] {
                            pending.append(contentsOf: children)
                        }
                        if let native = element as? NSView { pending.append(contentsOf: native.subviews) }
                    }
                    return nil
                }

                @MainActor func undoFromMenu() throws {
                    guard let menu = NSApp.mainMenu?.items.first(where: { $0.title.contains("Planner") })?.submenu else {
                        throw PlannerError.message("Missing Planner menu among " + (NSApp.mainMenu?.items.map(\.title).joined(separator: ", ") ?? "no menus"))
                    }
                    menu.delegate?.menuNeedsUpdate?(menu)
                    menu.update()
                    guard let command = menu.items.first(where: { $0.title.contains("Undo Planner Edit") }), command.isEnabled else {
                        throw PlannerError.message("Unavailable Undo Planner Edit among " + menu.items.map { $0.title + ($0.isEnabled ? "" : " (disabled)") }.joined(separator: ", "))
                    }
                    menu.performActionForItem(at: menu.index(of: command))
                }
                @MainActor func reloadedNote(_ id: UUID) throws -> Item {
                    guard let note = try planner.workspace?.read().first(where: { $0.id == id }) else { throw PlannerError.message("Saved demo note missing") }
                    return note
                }
                @MainActor func frontSheet() throws -> NSView {
                    guard var sheet = window.attachedSheet else { throw PlannerError.message("Missing sheet") }
                    while let nested = sheet.attachedSheet { sheet = nested }
                    guard let content = sheet.contentView else { throw PlannerError.message("Missing sheet content") }
                    return content
                }
                @MainActor func visiblePanel(containing title: String) throws -> NSView {
                    var infos: [String] = []
                    let candidates = (window.childWindows ?? []) + NSApp.windows.filter { $0 !== window } + [window]
                    for candidate in candidates where candidate.isVisible {
                        guard let content = candidate.contentView, content.bounds.width > 180, content.bounds.height > 90 else { continue }
                        do {
                            _ = try textPoint(title, in: content, region: .whole)
                            return content
                        } catch { infos.append("\(type(of: candidate)) \(content.bounds): " + error.localizedDescription) }
                    }
                    try capture(view, as: "timer-open-error")
                    throw PlannerError.message("Missing popover containing " + title + ". " + infos.joined(separator: " | "))
                }
                @MainActor func press(_ name: String) throws {
                    if name == "Rewrite line" {
                        let sheet = try frontSheet()
                        let line = try textPoint("Check in with Anna", in: sheet, region: .whole)
                        try clickControl("note-rewrite-line", in: sheet, fallback: CGPoint(x: 1 - 46 / sheet.bounds.width, y: line.y))
                        return
                    }
                    let ids = ["Rewrite line": "note-rewrite-line", "Summarize": "note-summarize",
                               "Create event": "event-save", "Save changes": "event-save", "All day": "event-all-day",
                               "Discard": "writing-discard", "Generate": "writing-generate", "Accept rewrite": "writing-apply",
                               "Insert summary": "writing-apply", "Save": "editor-save", "Create habit": "editor-save"]
                    try clickControl(ids[name] ?? name, in: frontSheet(), label: name)
                }
                @MainActor func clickControl(_ identifier: String, in view: NSView, label: String? = nil, fallback: CGPoint? = nil) throws {
                    if let point = controlCenter(identifier, in: view) { try click(view, at: point) }
                    else if let fallback { try click(view, at: fallback) }
                    // Vision can group the adjacent Block and Summarize controls on the same line.
                    else if let label { try click(view, at: textPoint(label, in: view, region: .whole, exact: identifier != "note-summarize")) }
                    else { throw PlannerError.message("Missing visible demo control " + identifier) }
                }
                @MainActor func content(of window: NSWindow) throws -> NSView {
                    guard let view = window.contentView else { throw PlannerError.message("Missing content") }
                    return view
                }
                @MainActor func enter(_ text: String, in view: NSView) throws {
                    guard let responder = view.window?.firstResponder as? NSTextView else { throw PlannerError.message("Text input was not focused") }
                    responder.insertText(text, replacementRange: responder.selectedRange())
                }
                @MainActor func click(_ view: NSView, at fraction: CGPoint) throws {
                    guard let target = view.window else { throw PlannerError.message("Missing demo window") }
                    let point = NSPoint(x: view.bounds.width * fraction.x, y: view.bounds.height * (view.isFlipped ? fraction.y : 1 - fraction.y))
                    let position = view.convert(point, to: nil)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: position, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                            NSApp.postEvent(event, atStart: false)
                        }
                    }
                }
                @MainActor func clickText(_ title: String, in view: NSView, region: CheckRegion = .whole, exact: Bool = false) async throws {
                    try click(view, at: textPoint(title, in: view, region: region, exact: exact))
                    try await Task.sleep(for: .milliseconds(220))
                }
                @MainActor func captureSheet(_ name:String) async throws {
                    try await Task.sleep(for:.milliseconds(700))
                    guard let sheet = window.attachedSheet?.contentView else { throw PlannerError.message("Missing " + name + " sheet.") }
                    try capture(sheet, as:name)
                }
                @MainActor func capture(_ view:NSView, as name:String) throws {
                    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                    guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw PlannerError.message("No window bitmap.") }
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    try bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent(name + ".png"))
                }
                if let issue = AssistantEngine.localIssue { print("On-device model: " + issue) }
                else {
                    let check = try await AssistantEngine.answer("Rewrite this single sentence concisely: I will review the checklist later today.", provider: .apple)
                    guard !check.isEmpty else { throw PlannerError.message("Empty on-device response") }
                    print("On-device generation succeeded.")
                }
                print("Native window checks passed.")
                exit(0)
            } catch { FileHandle.standardError.write(Data(error.localizedDescription.utf8)); exit(1) }
        }
    }
}
#endif
