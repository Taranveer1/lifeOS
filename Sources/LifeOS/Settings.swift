import SwiftUI
import AppKit

struct ConnectionsView: View {
    var embedded = false
    @EnvironmentObject private var planner: Planner
    @State private var comparison: RecoveredNote?
    @State private var webhookSettings = false
    @State private var verifying = false
    @State private var checkStatus = ""

    private let sections = [
        ("Apple & iCloud", "icloud"), ("Connections", "link"), ("Webhooks", "point.3.connected.trianglepath.dotted"), ("Assistant", "sparkles"),
        ("Focus", "timer"), ("Appearance", "circle.lefthalf.filled"), ("Shortcuts", "keyboard"), ("Archive", "archivebox")
    ]

    var body: some View {
        VStack(spacing: 0) {
            if embedded {
                HStack { Button { planner.connections = false } label: { Label("Back to " + planner.title, systemImage: "chevron.left") }.buttonStyle(PlannerActionStyle()); Spacer() }.padding(14)
            } else { PlannerSheetHeader(title: "Settings", icon: "slider.horizontal.3", escapeCloses: true) }
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    if geometry.size.width < 820 {
                        Picker("Settings", selection: $planner.settingsTab) {
                            ForEach(sections, id: \.0) { section in Text(section.0).tag(section.0) }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                    HStack(spacing: 0) {
                        if geometry.size.width >= 820 {
                            sectionSidebar
                            Divider()
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(planner.settingsTab).font(.system(size: 23, weight: .bold)).tracking(-0.6)
                                    .accessibilityAddTraits(.isHeader)
                                switch planner.settingsTab {
                                case "Apple & iCloud": appleSettings
                                case "Webhooks":
                                    OutboundWebhookSettings(hooks: planner.outboundHooks)
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text("Inbound webhooks").font(.headline)
                                        Text("Create tasks in a shared list from another app.").foregroundStyle(muted)
                                        Button("Manage list webhooks") { webhookSettings = true }.buttonStyle(PlannerActionStyle())
                                    }.plannerCard()
                                case "Connections":
                                    IntegrationSettings().buttonStyle(PlannerActionStyle()).toggleStyle(.switch).controlSize(.small).plannerCard()
                                case "Assistant": AssistantSettings().plannerCard()
                                case "Focus": FocusPreferences(timer: planner.focus).plannerCard()
                                case "Shortcuts": ShortcutSettings()
                                case "Archive":
                                    if planner.archivedItems.isEmpty { ContentUnavailableView("Archive is empty", systemImage: "archivebox") }
                                    ForEach(planner.archivedItems) { item in HStack { Text(item.title); Spacer(); Button("Restore") { planner.archive(item, restore: true) } }.plannerCard() }
                                default: AppearanceSettings()
                                }
                            }.frame(maxWidth: 760, alignment: .leading).padding(22).frame(maxWidth: .infinity, alignment: .center)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(soft.opacity(0.35)).id(planner.settingsTab)
                    }
                }
            }
        }.frame(minWidth: embedded ? nil : 680, idealWidth: embedded ? nil : 680, maxWidth: embedded ? .infinity : 680, minHeight: embedded ? nil : 545, maxHeight: embedded ? .infinity : 545).modifier(PlannerSurface())
            .sheet(isPresented: $webhookSettings) { SharedListSettings(initialSection: "Webhooks") }
            .sheet(item: $comparison) { NoteComparison(recovered: $0) }
    }

    private var sectionSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(sections, id: \.0) { section in
                let selected = planner.settingsTab == section.0
                Button { planner.settingsTab = section.0 } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.1).frame(width: 16).foregroundStyle(selected ? coral : .secondary)
                        Text(section.0).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                    }.padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).frame(height: 34)
                        .background(selected ? paper : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .overlay { if selected { RoundedRectangle(cornerRadius: 9).strokeBorder(ink.opacity(0.07)).allowsHitTesting(false) } }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings-tab-" + section.0.lowercased())
            }
            Spacer()
        }.padding(10).frame(width: 164).background(soft.opacity(0.68))
    }

    @ViewBuilder private var appleSettings: some View {
        if !planner.demo, let root = planner.workspace?.url { MacTaskSyncSetting(bridge:planner.taskMirror,root:root).plannerCard() }
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show tasks in Apple Calendar", isOn: Binding(
                get: { planner.calendarPlanSyncEnabled },
                set: { planner.setCalendarPlanSyncEnabled($0) }
            )).font(.headline).toggleStyle(.switch).controlSize(.small)
                .disabled(planner.demo)
                .accessibilityIdentifier("calendar-plan-sync")
            Text("Scheduled tasks appear in the LifeOS Planner calendar. Pausing sync keeps existing entries.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(planner.calendarPlanSyncStatus).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !planner.demo {
                if !planner.apple.authorized(.calendar) {
                    Button("Connect Calendar…") { Task { await planner.connect(.calendar) } }
                        .buttonStyle(PlannerActionStyle())
                } else if planner.calendarPlanSyncEnabled {
                    Button("Sync now") { planner.refresh() }.buttonStyle(PlannerActionStyle())
                }
            }
        }.plannerCard()
        serviceCard(.calendar)
        workspaceCard
    }

    private func serviceCard(_ service: AppleService) -> some View {
        let authorized = planner.apple.authorized(service)
        let lists = planner.sources[service] ?? []
        let writable = lists.filter { $0.writable && planner.selectedSources[service, default: []].contains($0.id) }
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: service.symbol).foregroundStyle(coral)
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.rawValue).font(.headline)
                    Text(authorized ? "Full access" : "macOS permission required").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(authorized ? "Refresh" : "Connect…") {
                    if authorized { planner.refresh() } else { Task { await planner.connect(service) } }
                }.buttonStyle(PlannerActionStyle()).disabled(planner.demo)
            }
            if let issue = planner.integrationErrors[service.rawValue] { Text(issue).font(.callout).foregroundStyle(.red) }
            if lists.isEmpty {
                Text("Choose the calendars you want to see and edit in LifeOS.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Divider()
                ForEach(lists) { list in
                    Toggle(isOn: Binding(get: { planner.selectedSources[service, default: []].contains(list.id) },
                                         set: { _ in planner.toggleSource(list.id, service: service) })) {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(list.title).lineLimit(2)
                                Text(list.account).font(.caption).foregroundStyle(.secondary)
                            }
                            if !list.writable { Image(systemName: "lock").font(.caption).accessibilityLabel("Read-only") }
                            Spacer()
                            if let time = planner.lastRefresh[list.id] {
                                Text(time.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                    .help("Last successful refresh")
                            }
                        }
                    }.toggleStyle(.switch).controlSize(.mini)
                }
            }
            if !writable.contains(where: { $0.id == planner.destinations[service] }) {
                Text("Choose a writable destination to save new items to this service.").font(.caption).foregroundStyle(.secondary)
            }
            if !writable.isEmpty {
                Picker("Save new \(service == .calendar ? "events" : "tasks") to", selection: Binding(
                    get: { planner.destinations[service] ?? "" }, set: { planner.setDefault($0, service: service) }
                )) {
                    ForEach(writable) { Text("\($0.title) · \($0.account)").tag($0.id) }
                }
            }
        }.plannerCard()
    }

    private var workspaceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("LifeOS workspace", systemImage: "icloud").font(.headline)
            Text(planner.workspacePath).font(.callout).textSelection(.enabled)
            if let time = planner.lastRefresh["Workspace"] {
                Text("Last read " + time.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(planner.recoveredNotes) { note in
                Button("Compare recovered edit · " + note.item.title) { comparison = note }
            }
            Text("Choose a dedicated folder in iCloud Drive to sync your notes, attachments, and planner details between Macs.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Choose folder…") { planner.chooseFolder() }
                Button("Export backup…") { planner.exportArchive() }
                Button("Restore backup…") { planner.importArchive() }
                Button("Show in Finder") { if let url = planner.workspace?.url { NSWorkspace.shared.open(url) } }
            }.buttonStyle(PlannerActionStyle())
        }.plannerCard()
    }
}
struct AppearanceSettings: View {
    @AppStorage("calendar.span") var span = 3
    @AppStorage("appearance") var appearance = "Dark"
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Workspace appearance", selection: $appearance) {
                    Text("Light").tag("Light")
                    Text("Dark").tag("Dark")
                    Text("System").tag("System")
                }
                Picker("Calendar view", selection: $span) {
                    ForEach([2, 3, 4, 7, 0], id: \.self) { days in
                        Text(days == 0 ? "Month" : days == 7 ? "Week" : "\(days) days").tag(days)
                    }
                }
            }.plannerCard()

        }
    }
}
enum CaptureParser {
    static func parse(_ input: String, now: Date = .now) -> (title: String, date: Date?, tags: [String], hasTime: Bool) {
        var words = input.split(whereSeparator: \.isWhitespace).map(String.init)
        var tags: [String] = []
        words.removeAll { word in
            guard word.hasPrefix("#"), word.count > 1 else { return false }
            let tag = String(word.dropFirst())
            if !tags.contains(tag) { tags.append(tag) }
            return true
        }
        let calendar = Calendar.current
        var time: (hour: Int, minute: Int)?
        for index in words.indices.reversed() {
            var token = words[index].lowercased()
            let separatePeriod = ["am", "pm"].contains(token) && index > 0
            let start = separatePeriod ? index - 1 : index
            if separatePeriod { token = words[start].lowercased() + token }
            if token.hasPrefix("@") { token.removeFirst() }
            let am = token.hasSuffix("am"), pm = token.hasSuffix("pm")
            if am || pm { token.removeLast(2) }
            guard token.range(of: #"^[0-9]{1,2}(:[0-9]{2})?$"#, options: .regularExpression) != nil,
                  am || pm || token.contains(":") else { continue }
            let parts = token.split(separator: ":").compactMap { Int($0) }
            let hour = parts[0], minute = parts.count == 2 ? parts[1] : 0
            guard minute < 60, (am || pm ? 1...12 : 0...23).contains(hour) else { continue }
            time = (am || pm ? hour % 12 + (pm ? 12 : 0) : hour, minute)
            let first = start > 0 && words[start - 1].lowercased() == "at" ? start - 1 : start
            words.removeSubrange(first...index)
            break
        }
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        var date: Date?
        for index in words.indices {
            let word = words[index].lowercased()
            var first = index
            let offset: Int
            if word == "today" || word == "tomorrow" { offset = word == "today" ? 0 : 1 }
            else if let weekday = weekdays.firstIndex(of: word) {
                let on = index > 0 && words[index - 1].lowercased() == "on"
                guard on || index == words.count - 1 else { continue }
                if on { first -= 1 }
                offset = (weekday + 1 - calendar.component(.weekday, from: now) + 7) % 7
            } else { continue }
            date = calendar.date(byAdding: .day, value: offset, to: now)
            words.removeSubrange(first...index)
            break
        }
        if let time { date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: date ?? now) }
        return (words.joined(separator: " "), date, tags, time != nil)
    }
}
extension Planner {
    func exportArchive() {
        guard let source = workspace else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "LifeOS Backup.lifeosbackup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try source.exportArchive(to: url, sessions: focus.log.sessions ?? [], priority: boardPriority)
        } catch { message = error.localizedDescription }
    }
    func importArchive() {
        let panel = NSOpenPanel(); panel.message = "Choose a LifeOS workspace backup."
        guard panel.runModal() == .OK, let url = panel.url, let workspace else { return }
        do {
            let metadata = try workspace.importArchive(from: url) { summary in
                let alert = NSAlert()
                alert.messageText = "Restore into this workspace?"
                alert.informativeText = summary
                alert.addButton(withTitle: "Restore")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { throw CancellationError() }
                if self.taskMirror.enabled { self.taskMirror.pause() }
            }
            restoreMetadata(metadata)
            refresh()
        } catch is CancellationError { return }
        catch { message = error.localizedDescription }
    }
}

private struct ShortcutSettings: View {
    var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("Keyboard shortcuts").font(.headline)
                ForEach([["Search tasks and lists", "⌘F / ⌘K"], ["New item on this page", "⌘N"],
                         ["New event", "⇧⌘N"], ["New note", "⌥⌘N"],
                         ["Quick capture from any app", "⌃⌥Space"], ["Connections & settings", "⌘,"]], id: \.self) { shortcut in
                    LabeledContent(shortcut[0]) {
                        Text(shortcut[1]).font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(soft, in: RoundedRectangle(cornerRadius: 5))
                    }
                }
            }.plannerCard()
    }
}

private struct MacTaskSyncSetting: View {
    @ObservedObject var bridge: TaskReminderBridge
    let root: URL
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("iPhone task sync").font(.headline)
            Text("Use the LifeOS Tasks list in iCloud Reminders on both devices.")
            Text(bridge.status).font(.caption)
            TaskSyncReview(bridge: bridge) { await bridge.sync(roots: [root]) }
            HStack {
                Button(bridge.enabled ? "Sync now" : "Connect Reminders") {
                    Task { if !bridge.enabled { await bridge.enable() }; await bridge.sync(roots:[root]) }
                }
                if bridge.enabled { Button("Pause sync") { bridge.pause() } }
            }
        }
    }
}
