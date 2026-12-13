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

    static func runIfRequested(planner: Planner, reopen: @escaping () -> Void, openMenu: @escaping () -> NSView?) {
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
                try await checkPlanningWorkspace()
                @MainActor func checkPlanningWorkspace() async throws {
                    guard planner.page == .home, !planner.showRail else { throw PlannerError.message("Expected Home at launch") }
                    _ = try textPoint("Task queue", in: view, region: .main)
                    _ = try textPoint("Backlog", in: view, region: .main)
                    try capture(view, as: "workspace-home")
                    try await clickText("Open board", in: view, region: .main)
                    guard planner.page == .plan, planner.boardList == nil else { throw PlannerError.message("Home did not open the all-task board") }
                    try await clickText("Home", in: view, region: .sidebar)
                    guard planner.page == .home else { throw PlannerError.message("Sidebar did not return to Home") }
                    planner.navigate(.lists)
                    try await Task.sleep(for: .milliseconds(300))
                    _ = try textPoint("Create list", in: view, region: .main)
                    try capture(view, as: "list-dashboard")
                    planner.navigate(.plan)
                    try await Task.sleep(for: .milliseconds(200))
                    planner.capture = true
                    try await captureSheet("workspace-search")
                    let palette = try frontSheet()
                    try enter("/lists", in: palette)
                    try await Task.sleep(for: .milliseconds(200))
                    try capture(palette, as: "search-lists")
                    planner.capture = false
                    try await Task.sleep(for: .milliseconds(250))
                    planner.connections = true
                    planner.settingsTab = "Shortcuts"
                    try await Task.sleep(for: .milliseconds(250))
                    _ = try textPoint("Back to Task board", in: view, region: .whole)
                    try capture(view, as: "workspace-settings")
                    planner.settingsTab = "Webhooks"
                    try await Task.sleep(for: .milliseconds(200))
                    try await clickText("Add destination", in: view, region: .main)
                    try await captureSheet("outbound-webhook")
                    let hookSheet = try frontSheet()
                    try await clickText("Cancel", in: hookSheet)
                    planner.navigate(.plan)
                    try await Task.sleep(for: .milliseconds(250))
                    let weekHeader = try textPoint("This week", in: view, region: .main, exact: true)
                    let todayHeader = try textPoint("Today", in: view, region: .main, exact: true)
                    let laneWidth = todayHeader.x - weekHeader.x
                    try clickControl("lane-composer-This week", in: view, fallback: CGPoint(x: weekHeader.x + laneWidth - 56 / view.bounds.width, y: weekHeader.y))
                    try await Task.sleep(for: .milliseconds(400))
                    guard let composer = NSApp.windows.first(where: { $0.isVisible && $0 != window && $0.firstResponder is NSTextView })?.contentView else {
                        throw PlannerError.message("Lane composer did not open with its title focused.")
                    }
                    try enter("Review estimate", in: composer)
                    try clickControl("estimate-30", in: composer, label: "30 min")
                    try await Task.sleep(for: .milliseconds(200))
                    try await clickText("Tomorrow", in: composer)
                    try capture(composer, as: "lane-composer")
                    try await clickText("Add task", in: composer)
                    guard let estimated = planner.active.first(where: { $0.title == "Review estimate" }),
                          estimated.estimatedMinutes == 30, estimated.allDay, estimated.date.map(Calendar.current.isDateInTomorrow) == true, PlanningLane.lane(for: estimated, on: .now) == .week,
                          planner.remove(estimated) else { throw PlannerError.message("Lane composer did not save the estimate in This week") }
                    planner.createOnPage()
                    try await Task.sleep(for: .milliseconds(350))
                    try enter("Return library books", in: view)
                    guard let submit = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { throw PlannerError.message("Could not submit the backlog entry") }
                    window.sendEvent(submit)
                    try await Task.sleep(for: .milliseconds(250))
                    guard planner.page == .plan, let captured = planner.active.first(where: { $0.title == "Return library books" }),
                          captured.date == nil, PlanningLane.lane(for: captured, on: .now) == .backlog
                    else { throw PlannerError.message("Task did not arrive in Backlog") }
                    try capture(view, as: "backlog-capture")
                    try enter("Capture one more", in: view)
                    window.sendEvent(submit)
                    try await Task.sleep(for: .milliseconds(220))
                    guard let second = planner.active.first(where: { $0.title == "Capture one more" }), planner.remove(second) else {
                        throw PlannerError.message("Return did not keep backlog capture ready for the next task")
                    }
                    window.setContentSize(NSSize(width: 770, height: 595))
                    try await Task.sleep(for: .milliseconds(350))
                    try await clickText("This week", in: view, region: .main, exact: true)
                    try capture(view, as: "compact-week-board")
                    planner.createOnPage()
                    try await Task.sleep(for: .milliseconds(180))
                    try enter("Check compact capture", in: view)
                    window.sendEvent(submit)
                    try await Task.sleep(for: .milliseconds(350))
                    _ = try textPoint("Check compact capture", in: view, region: .main)
                    guard let compactTask = planner.active.first(where: { $0.title == "Check compact capture" }),
                          planner.remove(compactTask) else { throw PlannerError.message("Compact capture did not reveal the new backlog task") }
                    try await clickText("This week", in: view, region: .main, exact: true)
                    planner.defaults.set("Woday", forKey: "appearance")
                    try await Task.sleep(for: .milliseconds(300))
                    try capture(view, as: "compact-week-light")
                    planner.edit(captured)
                    try await captureSheet("task-editor-light")
                    let taskSheet = try frontSheet()
                    _ = try textPoint("Repeat", in: taskSheet, region: .whole)
                    if let responder = taskSheet.window?.firstResponder as? NSTextView,
                       responder.string == captured.title && responder.selectedRange().length > 0 {
                        throw PlannerError.message("Opening the task editor selected the existing title")
                    }
                    planner.editor = nil
                    planner.defaults.set("Dark", forKey: "appearance")
                    try await Task.sleep(for: .milliseconds(300))
                    window.setContentSize(NSSize(width: 1180, height: 595))
                    try await Task.sleep(for: .milliseconds(350))
                    try await clickText("Integrations", in: view, region: .sidebar)
                    try await Task.sleep(for: .milliseconds(450))
                    let apps = try frontSheet()
                    try capture(apps, as: "integrations-catalog")
                    try await clickText("Microsoft To Do", in: apps, exact: true)
                    _ = try textPoint("Sign in with Microsoft", in: apps, region: .whole)
                    try capture(apps, as: "microsoft-connection")
                    try clickControl("sheet-close", in: apps, fallback: CGPoint(x: 1 - 52 / apps.bounds.width, y: 51 / apps.bounds.height))
                    try await Task.sleep(for: .milliseconds(350))
                    try clickControl("list-sharing", in: view, label: "Share")
                    try await Task.sleep(for: .milliseconds(350))
                    let share = try frontSheet()
                    _ = try textPoint("Join a list", in: share, region: .whole)
                    try capture(share, as: "share-list")
                    try await closeSharingSheet(share)
                    for owner in [true, false] {
                        let name = owner ? "Owner demo" : "Editor demo"
                        let list = SharedList(url: URL(fileURLWithPath: "/demo/" + UUID().uuidString), name: name, owner: owner)
                        planner.setSyncPaused(true, for: list)
                        try planner.rememberList(list)
                        try await Task.sleep(for: .milliseconds(200))
                        try clickControl("list-sharing", in: view, label: "Share")
                        try await Task.sleep(for: .milliseconds(300))
                        let sheet = try frontSheet()
                        _ = try textPoint("Copy invitation", in: sheet, region: .whole)
                        try capture(sheet, as: owner ? "sharing-owner" : "sharing-editor")
                        try await closeSharingSheet(sheet)
                    }
                    planner.boardList = nil
                    try await Task.sleep(for: .milliseconds(250))
                    try clickControl("board-start-" + captured.id.uuidString, in: view, fallback: try textPoint("Start", in: view, region: .main, exact: true))
                    try await Task.sleep(for: .milliseconds(350))
                    guard planner.focus.log.session?.taskID == captured.id,
                          planner.storedRecord(id: captured.id)?.plannedDay == Item.dayKey(.now) else {
                        throw PlannerError.message("Starting the backlog task did not focus it and plan it for today")
                    }
                    try capture(view, as: "board-focus")
                    try await Task.sleep(for: .milliseconds(500))
                    guard let floating = NSApp.windows.first(where: { $0.title == "Focus" && $0.isVisible }),
                          let panel = floating.contentView else { throw PlannerError.message("Floating focus window did not open") }
                    try capture(panel, as: "floating-focus")
                    let header = try textPoint("Today", in: panel, region: .whole)
                    try clickControl("toggle-focus-size", in: panel, fallback: CGPoint(x: 1 - 28 / panel.bounds.width, y: header.y))
                    try await Task.sleep(for: .milliseconds(350))
                    guard panel.bounds.width < 325 else { throw PlannerError.message("The focus panel did not shrink") }
                    try capture(panel, as: "floating-pill")
                    let pillTitle = try textPoint("Return", in: panel, region: .whole)
                    try clickControl("toggle-focus-size", in: panel, fallback: CGPoint(x: 1 - 21 / panel.bounds.width, y: pillTitle.y))
                    try await Task.sleep(for: .milliseconds(350))
                    try await clickText("Pause", in: panel)
                    floating.close()
                    window.makeKeyAndOrderFront(nil)
                    guard planner.focus.log.session?.deadline == nil else { throw PlannerError.message("Focus did not pause") }
                    try await clickText("Resume", in: view, region: .main)
                    try clickControl("board-finish", in: view, label: "Done")
                    try await Task.sleep(for: .milliseconds(300))
                    guard planner.focus.log.session == nil,
                          let finished = planner.storedRecord(id: captured.id), finished.completed,
                          planner.focus.log.seconds[captured.id, default: 0] > 0,
                          planner.remove(finished) else { throw PlannerError.message("Completing focus did not save task and time") }
                    try await clickText("Matrix", in: view, region: .main)
                    _ = try textPoint("Do later today", in: view, region: .main)
                    try capture(view, as: "task-matrix")
                    try await clickText("Calendar", in: view, region: .main, exact: true)
                    try capture(view, as: "task-calendar")
                    planner.navigate(.analytics)
                    try await Task.sleep(for: .milliseconds(300))
                    try capture(view, as: "task-reports")
                    for (tab, heading) in [("Sessions", "Session history"), ("Habits", "Focus by weekday")] {
                        try await clickText(tab, in: view, region: .main, exact: true)
                        _ = try textPoint(heading, in: view, region: .main)
                        try capture(view, as: "reports-" + tab.lowercased())
                    }
                    planner.connections = true
                    for section in ["Apple & iCloud", "Connections", "Assistant", "Focus", "Appearance", "Shortcuts", "Archive", "Webhooks"] {
                        planner.settingsTab = section
                        try await Task.sleep(for: .milliseconds(170))
                        _ = try textPoint(section, in: view, region: .main)
                        try capture(view, as: "settings-" + section.lowercased())
                    }
                    try await clickText("Back to Analytics", in: view)
                    guard planner.page == .analytics, !planner.connections else { throw PlannerError.message("Settings lost the previous page") }
                    let longList = "Research and development planning for the next release"
                    let longTask = try planner.captureBoardTask("Review the complete project requirements and schedule the cross-team planning meeting", folder: longList, lane: .backlog, minutes: 45, due: .now)
                    planner.boardList = longList
                    planner.navigate(.plan)
                    for (width, appearance) in [(770, "Light"), (1450, "Dark")] {
                        planner.defaults.set(appearance, forKey: "appearance")
                        window.setContentSize(NSSize(width: CGFloat(width), height: 620))
                        try await Task.sleep(for: .milliseconds(300))
                        try await clickText("Board", in: view, region: .main, exact: true)
                        _ = try textPoint("Review the complete", in: view, region: .main)
                        try capture(view, as: "board-layout-" + String(width))
                    }
                    guard planner.remove(longTask) else { throw PlannerError.message("Could not clean up layout fixture") }
                    planner.boardList = nil
                    window.setContentSize(NSSize(width: 1180, height: 595))
                    let source = Item(kind: .note, title: "Room booking", body: "Remember to reserve the library study room.")
                    guard planner.save(source, original: nil, destination: nil, selectSaved: false) else { throw PlannerError.message("Could not save source note") }
                    planner.navigate(.notes)
                    try await Task.sleep(for: .milliseconds(350))
                    try clickControl("review-notes", in: view, label: "Find follow-ups")
                    try await captureSheet("follow-up-review")
                    let review = try frontSheet()
                    _ = try textPoint("Choose photos", in: review, region: .whole)
                    try clickControl("generate-follow-ups", in: review, label: "Review for follow-ups")
                    var addPoint: CGPoint?
                    for _ in 0..<90 {
                        try await Task.sleep(for: .milliseconds(500))
                        addPoint = try? textPoint("Add to backlog", in: review, region: .whole)
                        if addPoint != nil { break }
                    }
                    guard let addPoint else { try capture(review, as: "review-check-error"); throw PlannerError.message("Review did not show a source-backed action") }
                    try capture(review, as: "follow-up-suggestions")
                    try click(review, at: addPoint)
                    try await Task.sleep(for: .milliseconds(350))
                    guard planner.active.contains(where: { $0.kind == .task && !$0.links.isEmpty && $0.boardPlacement == .backlog }) else { throw PlannerError.message("Accepted suggestion did not create a linked backlog task") }
                    try clickControl("sheet-close", in: review, fallback: CGPoint(x: 1 - 34 / review.bounds.width, y: 35 / review.bounds.height))
                    try await Task.sleep(for: .milliseconds(300))
                    planner.navigate(.calendar)
                    try await Task.sleep(for: .milliseconds(250))
                    try capture(view, as: "calendar")
                    guard let menu = openMenu() else { throw PlannerError.message("Status item did not open the task queue") }
                    try await Task.sleep(for: .milliseconds(350))
                    try capture(menu, as: "menu-focus-queue")
                    try await clickText("Start Pomodoro", in: menu)
                    guard let active = planner.focus.log.session, active.taskID != nil, active.taskClock == nil,
                          active.phase == .focus else { throw PlannerError.message("Menu Start did not begin a task Pomodoro") }
                    // Allow the floating window to finish becoming key before reopening the transient status popover.
                    try await Task.sleep(for: .milliseconds(500))
                    guard let running = openMenu() else { throw PlannerError.message("Could not reopen the session controls") }
                    try await Task.sleep(for: .milliseconds(350))
                    try capture(running, as: "menu-pomodoro")
                    try clickControl("focus-break", in: running, label: "Break")
                    for _ in 0..<40 where planner.focus.log.session?.phase == .focus {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    guard planner.focus.log.session?.phase == .shortBreak else { throw PlannerError.message("Menu break action failed") }
                    planner.focus.end()

                }

                @MainActor func closeSharingSheet(_ sheet: NSView) async throws {
                    try clickControl("sheet-close", in: sheet, fallback: CGPoint(x: 1 - 33 / sheet.bounds.width, y: 35 / sheet.bounds.height))
                    for _ in 0..<20 {
                        try await Task.sleep(for: .milliseconds(50))
                        if window.attachedSheet == nil { return }
                    }
                    throw PlannerError.message("Shared lists did not dismiss")
                }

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

                @MainActor func frontSheet() throws -> NSView {
                    guard var sheet = window.attachedSheet else { throw PlannerError.message("Missing sheet") }
                    while let nested = sheet.attachedSheet { sheet = nested }
                    guard let content = sheet.contentView else { throw PlannerError.message("Missing sheet content") }
                    return content
                }
                @MainActor func clickControl(_ identifier: String, in view: NSView, label: String? = nil, fallback: CGPoint? = nil) throws {
                    if let point = controlCenter(identifier, in: view) { try click(view, at: point) }
                    else if let fallback { try click(view, at: fallback) }
                    // Vision can group the adjacent Block and Summarize controls on the same line.
                    else if let label { try click(view, at: textPoint(label, in: view, region: .whole, exact: identifier != "note-summarize")) }
                    else { throw PlannerError.message("Missing visible demo control " + identifier) }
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
