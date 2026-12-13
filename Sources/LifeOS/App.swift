import SwiftUI
import AppKit
import Carbon
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hotKey: EventHotKeyRef?
    private var menuBar: PlannerStatusItem?
    @MainActor func installMenuBar(planner: Planner, showMain: @escaping () -> Void, showFocus: @escaping () -> Void) {
        if menuBar == nil { menuBar = PlannerStatusItem(planner: planner, showMain: showMain, showFocus: showFocus) }
    }
    #if DEBUG
    @MainActor func openCheckMenu() -> NSView? { menuBar?.openCheckMenu() }
    #endif
    static var showCapture: (() -> Void)?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        #if DEBUG
        WindowCheck.ensureDemoWindow()
        #endif
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
            DispatchQueue.main.async { AppDelegate.showCapture?() }
            return noErr
        }, 1, &event, nil, nil)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4c494645, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }
}

struct LifeOSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var planner: Planner
    @Environment(\.openWindow) private var openWindow
    init() {
        let demo = CommandLine.arguments.contains("--demo")
        let dir = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("LifeOS-Demo-\(ProcessInfo.processInfo.processIdentifier)") : nil
        _planner = StateObject(wrappedValue: Planner(demo: demo, directory: dir, initialPage: .home))
    }
    var body: some Scene {
        Window("LifeOS", id: "main") {
            WorkspaceView().environmentObject(planner).defaultAppStorage(planner.defaults)
                #if DEBUG
                .transformEnvironment(\.writingBackend) { backend in
                    if planner.demo && CommandLine.arguments.contains("--window-check") {
                        backend = WritingBackend(availabilityIssue: { nil }, respond: { _, _ in "Confirm the launch checklist with Anna." })
                    }
                }
                #endif
                .onAppear {
                delegate.installMenuBar(planner: planner, showMain: showMain) { NSApp.activate(ignoringOtherApps: true); openWindow(id: "task-focus") }
                AppDelegate.showCapture = {
                    NSApp.activate(ignoringOtherApps:true); openWindow(id:"main"); planner.capture = true
                }
                #if DEBUG
                WindowCheck.runIfRequested(planner: planner, reopen: showMain, openMenu: { delegate.openCheckMenu() })
                #endif
            }.onOpenURL { url in
                if url.scheme == "lifeos", url.host == "join",
                   let invite = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "invite" })?.value {
                    planner.navigate(.plan); planner.pendingListInvitation = invite
                }
                if url.scheme == "lifeos", url.host == "item", let id = UUID(uuidString:url.lastPathComponent) { planner.select(id) }
            }
        }.windowStyle(.hiddenTitleBar).windowToolbarStyle(.unifiedCompact).defaultSize(width: 1120, height: 735)
            .defaultLaunchBehavior(.presented)
            .restorationBehavior(planner.demo ? .disabled : .automatic)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button(planner.creationLabel) { openWindow(id: "main"); planner.createOnPage() }.keyboardShortcut("n")
                    Button("New event") { openWindow(id: "main"); planner.new(.event) }.keyboardShortcut("n", modifiers: [.shift,.command])
                    Button("New note") { openWindow(id: "main"); planner.new(.note) }.keyboardShortcut("n", modifiers: [.option,.command])
                    Button("Search tasks and lists…") { openWindow(id: "main"); planner.capture = true }.keyboardShortcut("f")
                    Button("Search and capture…") { openWindow(id: "main"); planner.capture = true }.keyboardShortcut("k")
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Connections & settings…") { openWindow(id: "main"); planner.connections = true }.keyboardShortcut(",")
                }
                CommandMenu("Planner") {
                    ForEach([Page.home,.plan,.notes,.calendar,.analytics,.archive,.trash], id: \.self) { p in Button(p.label) { openWindow(id: "main"); planner.navigate(p) } }
                    Button("Planner assistant…") { openWindow(id: "main"); planner.openRail(.assistant) }.keyboardShortcut("j")
                    Button("Undo Planner Edit") {
                        if planner.canUndoEdit { planner.undoEdit() }
                        else { planner.message = "There are no planner edits to undo in this session." }
                    }.keyboardShortcut("z", modifiers: [.command,.option])
                    Button("Redo planner edit") { planner.redoEdit() }.disabled(!planner.canRedoEdit).keyboardShortcut("z", modifiers: [.command, .option, .shift])
                    Divider(); Button("Refresh connections") { planner.refresh() }.keyboardShortcut("r")
                }
            }
        Window("Focus", id: "task-focus") {
            FloatingTaskFocus(timer: planner.focus).environmentObject(planner).defaultAppStorage(planner.defaults)
        }.windowLevel(.floating).windowResizability(.contentSize).defaultLaunchBehavior(.suppressed)
    }
    private func showMain() { NSApp.activate(ignoringOtherApps: true); openWindow(id: "main") }
}

@MainActor private final class PlannerStatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var observations = Set<AnyCancellable>()

    init(planner: Planner, showMain: @escaping () -> Void, showFocus: @escaping () -> Void) {
        super.init()
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(toggle)
        button.imagePosition = .imageLeading
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.font = font
        button.setAccessibilityIdentifier("lifeos-menu-bar")
        let menu = MenuBarPlanner(timer: planner.focus, showFocus: { [weak self] in
            self?.popover.performClose(nil)
            showFocus()
        }) { [weak self] in
            self?.popover.performClose(nil)
            showMain()
        }.environmentObject(planner).defaultAppStorage(planner.defaults)
        let controller = NSHostingController(rootView: menu)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.behavior = .transient
        let timer = planner.focus
        timer.$log.combineLatest(planner.$topBarTaskID, planner.$items)
            .map { log, pinnedID, items in
                let task = TopBarTask.resolve(session: log.session, pinnedID: pinnedID, items: items)
                let title = task?.title
                return (session: log.session, title: title, shortTitle: title.map { Self.compactTitle($0, font: font) })
            }
            .combineLatest(timer.$now)
            .sink { [weak button] state, date in
                guard let button else { return }
                var text = state.shortTitle ?? ""
                var description = ["LifeOS"]
                if let title = state.title { description.append(title) }
                let symbol: String
                if let session = state.session {
                    let paused = session.deadline == nil
                    symbol = paused ? "pause.circle" : session.phase == .focus ? "timer" : "cup.and.saucer"
                    let time = session.clockText(at: date)
                    text = text.isEmpty ? time : text + "  " + time
                    description.append(session.phase.rawValue + (paused ? " paused" : "") + " " + time)
                } else {
                    symbol = state.title == nil ? "sun.max" : "checklist"
                }
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                button.title = text.isEmpty ? "" : " " + text
                let label = description.joined(separator: " · ")
                button.toolTip = label
                button.setAccessibilityLabel(label)
            }.store(in: &observations)
    }

    private static func compactTitle(_ title: String, font: NSFont) -> String {
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let maxWidth: CGFloat = 150
        guard line.size(withAttributes: attributes).width > maxWidth else { return line }
        var prefix = ""
        for character in line {
            let next = prefix + String(character)
            guard (next + "…").size(withAttributes: attributes).width <= maxWidth else { break }
            prefix = next
        }
        return prefix.trimmingCharacters(in: .whitespaces) + "…"
    }

    #if DEBUG
    func openCheckMenu() -> NSView? {
        if !popover.isShown { item.button?.performClick(nil) }
        return popover.isShown ? popover.contentViewController?.view : nil
    }
    #endif

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
