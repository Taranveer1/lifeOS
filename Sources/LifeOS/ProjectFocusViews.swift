import SwiftUI

struct TaskEstimatePicker: View {
    @Binding var minutes: Int?
    var compact = false

    static func durationLabel(_ minutes: Int) -> String {
        Duration.seconds(Double(minutes) * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    var body: some View {
        if compact {
            let value = minutes.map(Self.durationLabel) ?? "Set estimate"
            Menu {
                Picker("Time estimate", selection: $minutes) { options }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 5) {
                    Text(value)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }.frame(minHeight: 25).contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel("Time estimate, " + value).help("Change time estimate")
        } else {
            Picker("Time estimate", selection: $minutes) { options }
        }
    }

    @ViewBuilder private var options: some View {
        Text("Unestimated").tag(Int?.none)
        ForEach(Array(Set([5,10,15,20,25,30,45,60,90,120] + [minutes].compactMap { $0 })).sorted(), id: \.self) { value in
            Text(compact ? Self.durationLabel(value) : "\(value) min").tag(Optional(value))
        }
    }
}

struct MenuBarPlanner: View {
    @EnvironmentObject private var planner: Planner
    @State private var budget = 20
    @State private var choosing: Bool
    @State private var finishedEvents: Set<UUID> = []
    @State private var showOverdue = false
    @State private var entry = ""
    @State private var feedback = ""
    @State private var lastCompleted: (id: UUID, day: Date)?
    let showMain: () -> Void

    init(initiallyChoosing: Bool, showMain: @escaping () -> Void) {
        _choosing = State(initialValue: initiallyChoosing)
        self.showMain = showMain
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: 30)) { tick in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "sun.max.fill").font(.title3).foregroundStyle(coral)
                            .frame(width: 33, height: 33).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Today").font(.system(size: 19, weight: .bold))
                            Text(tick.date.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.caption).foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                        ToolButton(icon: "arrow.up.forward.app", hint: "Open LifeOS", dark: true, action: showMain)
                    }.foregroundStyle(.white).padding(15).background(shell)
                    VStack(alignment: .leading, spacing: 12) {
                        FocusControls(timer: planner.focus)
                        HStack(spacing: 3) {
                            tab("Agenda", icon: "list.bullet", budgetTab: false)
                            tab("Find a task", icon: "timer", budgetTab: true)
                        }.padding(3).background(soft, in: Capsule())
                        if choosing { budgetView(now: tick.date) }
                        else { agenda(now: tick.date) }
                    }.padding(14)
                }
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(coral)
                TextField("Add a task for today…", text: $entry).textFieldStyle(.plain)
                    .accessibilityLabel("Add a task for today").onSubmit(addTask)
                Button(action: addTask) { Image(systemName: "return").frame(width: 23, height: 23) }
                    .buttonStyle(.plain).disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("Save task")
            }.padding(.horizontal, 10).frame(height: 34).background(soft, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 14).padding(.top, 11)
            HStack {
                if !feedback.isEmpty { Text(feedback).font(.caption).lineLimit(2) }
                if let lastCompleted {
                    Button("Undo") {
                        if let item = planner.active.first(where: { $0.id == lastCompleted.id }), item.isDone(on: lastCompleted.day) {
                            planner.toggle(item, on: lastCompleted.day, selectSaved: false)
                        }
                        self.lastCompleted = nil; feedback = planner.message ?? ""; planner.message = nil
                    }
                }
                Spacer()
                Button("Quick Add…") { showMain(); planner.capture = true }
                Button { showMain(); planner.connections = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
            }.buttonStyle(.plain).font(.caption).foregroundStyle(muted).padding(.horizontal, 17).padding(.vertical, 10)
        }.frame(width: 354, alignment: .leading).modifier(PlannerSurface())
            .onAppear {
                finishedEvents = []; budget = planner.defaults.object(forKey: "menu.budgetMinutes") as? Int ?? 20
                planner.refresh(focus: .now)
            }
            .onChange(of: budget) { _, minutes in planner.defaults.set(minutes, forKey: "menu.budgetMinutes") }
            .onChange(of: choosing) { _, value in planner.defaults.set(value, forKey: "menu.timeBudget") }
            .onChange(of: entry) { _, value in if !value.isEmpty { feedback = ""; lastCompleted = nil } }
    }

    private func tab(_ title: String, icon: String, budgetTab: Bool) -> some View {
        Button { choosing = budgetTab } label: {
            Label(title, systemImage: icon).font(.callout.weight(.semibold))
                .frame(maxWidth: .infinity).frame(height: 27)
                .foregroundStyle(choosing == budgetTab ? ink : muted)
                .background(choosing == budgetTab ? paper : .clear, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(choosing == budgetTab ? .isSelected : [])
    }

    private func agenda(now: Date) -> some View {
        let today = planner.active.filter { $0.isOnAgenda(on: now) && !$0.isDone(on: now) }
        let overdue = planner.active.filter { $0.kind == .task && !$0.completed && ($0.date ?? .distantFuture) < Calendar.current.startOfDay(for: now) }
        let inboxCount = planner.active.filter { $0.kind == .task && planner.isInInbox($0) }.count
        let events = today.filter { $0.kind == .event && !$0.allDay && ($0.end ?? $0.date ?? .distantPast) > now }
        let next = events.first
        let remaining = (showOverdue ? overdue.filter { !$0.isOnAgenda(on: now) } : []) + today.filter { $0.id != next?.id && ($0.kind != .event || $0.allDay || ($0.end ?? $0.date ?? .distantPast) > now) }
        return VStack(alignment: .leading, spacing: 8) {
            if let next, let start = next.date {
                Button { showMain(); planner.select(next.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(start <= now ? "Happening now" : "Up next", systemImage: "calendar").font(.caption.bold()).foregroundStyle(coral)
                        Text(next.title).lineLimit(2).font(.headline)
                        Text(start.formatted(date: .omitted, time: .shortened) + (next.end.map { " – " + $0.formatted(date: .omitted, time: .shortened) } ?? "")).font(.caption).foregroundStyle(muted)
                    }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(coral.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain)
            }
            if !overdue.isEmpty {
                Button { showOverdue.toggle() } label: {
                    HStack { Label("\(overdue.count) overdue", systemImage: "clock.badge.exclamationmark"); Spacer(); Image(systemName: showOverdue ? "chevron.down" : "chevron.right") }
                        .font(.caption.weight(.semibold)).foregroundStyle(coral).padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if inboxCount > 0 {
                Button { showMain(); planner.navigate(.inbox) } label: {
                    HStack { Label("\(inboxCount) in Inbox", systemImage: "tray"); Spacer(); Image(systemName: "chevron.right") }
                        .font(.caption.weight(.medium)).foregroundStyle(muted).padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if remaining.isEmpty && next == nil {
                Label(overdue.isEmpty ? "You’re clear for today" : "Nothing scheduled for today", systemImage: "checkmark.circle").foregroundStyle(muted).padding(.vertical, 12)
            } else if !remaining.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(remaining) { item in
                            HStack(spacing: 9) {
                                if item.kind == .task || item.kind == .habit {
                                    Button {
                                        planner.toggle(item, on: now, selectSaved: false)
                                        lastCompleted = planner.message == nil ? (item.id, now) : nil
                                        feedback = planner.message ?? "Completed “" + item.title + "”."
                                        planner.message = nil
                                    } label: {
                                        Image(systemName: "square").font(.system(size: 16)).foregroundStyle(muted)
                                    }.buttonStyle(.plain).disabled(item.readOnly).accessibilityLabel("Complete " + item.title)
                                } else { Image(systemName: item.kind.symbol).foregroundStyle(coral).frame(width: 16) }
                                Button { showMain(); planner.select(item.id) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).lineLimit(1).font(.callout.weight(.medium))
                                        if let date = item.date {
                                            let pastDue = item.kind == .task && date < Calendar.current.startOfDay(for: now)
                                            let showDeadline = item.kind == .task && !Calendar.current.isDate(date, inSameDayAs: now)
                                            Text(showDeadline ? "Due " + date.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened) : item.allDay ? "All day" : date.formatted(date: .omitted, time: .shortened))
                                                .foregroundStyle(pastDue ? coral : muted).font(.caption)
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if item.kind == .task { FocusButton(timer: planner.focus, task: item, compact: true).buttonStyle(.plain) }
                            }.frame(height: 42)
                        }
                    }
                }.frame(height: CGFloat(min(remaining.count, 5)) * 42)
            }
        }
    }

    private func addTask() {
        do { let title = try planner.addMenuTask(entry); entry = ""; feedback = "Added “" + title + "”." }
        catch { feedback = error.localizedDescription }
    }

    private func budgetView(now: Date) -> some View {
        let gap = TimeBudget(items: planner.active, requested: budget, now: now, finishedEvents: finishedEvents)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("Minutes").font(.caption).foregroundStyle(.secondary)
                Picker("Time available in minutes", selection: $budget) {
                    ForEach([5,10,20,30,45,60], id: \.self) { Text("\($0)").tag($0) }
                }.pickerStyle(.segmented).controlSize(.small).labelsHidden()
            }
            if planner.busy {
                ProgressView("Checking your calendar…").controlSize(.small)
            } else if planner.integrationErrors[AppleService.calendar.rawValue] != nil {
                Text("Calendar couldn’t refresh.").foregroundStyle(.secondary)
                Button("Retry") { planner.refresh(focus: .now) }
            } else if !gap.inProgress.isEmpty {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(gap.inProgress) { event in
                            HStack {
                                Text(event.title).lineLimit(1)
                                Spacer()
                                Button("I’m free now") { finishedEvents.insert(event.id) }
                                    .help("Ignore this event for these suggestions")
                            }.frame(height: 28)
                        }
                    }
                }.frame(height: CGFloat(min(4, gap.inProgress.count)) * 30)
            } else {
                if let next = gap.nextEvent, let start = next.date {
                    let when = start.formatted(date: Calendar.current.isDate(start, inSameDayAs: now) && !next.allDay ? .omitted : .abbreviated, time: next.allDay ? .omitted : .shortened)
                    Text("\(gap.minutes) min available · Next: \(next.title), \(when)")
                        .font(.caption).foregroundStyle(.secondary)
                } else { Text("Up to \(gap.minutes) min · visible calendars").font(.caption).foregroundStyle(.secondary) }
                if gap.suggestions.isEmpty {
                    let untimed = planner.active.filter { $0.kind == .task && !$0.completed && $0.state != .waiting && $0.estimatedMinutes == nil }
                    if gap.minutes > 0, !untimed.isEmpty {
                        Text("Tasks without estimates").font(.caption.weight(.semibold)).foregroundStyle(muted)
                        ForEach(untimed.prefix(3)) { task in
                            HStack {
                                Button(task.title) { showMain(); planner.select(task.id) }.buttonStyle(.plain).lineLimit(1)
                                Spacer()
                                FocusButton(timer: planner.focus, task: task, compact: true, minutesAvailable: gap.minutes).buttonStyle(.plain)
                            }.padding(.vertical, 3)
                        }
                    } else {
                        Text("No tasks fit this gap.").foregroundStyle(.secondary)
                        Button("View tasks") { showMain(); planner.navigate(.tasks) }
                    }
                } else {
                    ForEach(gap.suggestions) { task in
                        HStack {
                            Button {
                                showMain()
                                planner.navigate(task.folder.isEmpty ? .tasks : .folder(task.folder))
                                planner.select(task.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(task.title).lineLimit(2)
                                        if !task.folder.isEmpty { Text(task.folder).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    Text("\(task.estimatedMinutes ?? 0) min").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }.contentShape(Rectangle()).padding(.vertical, 3)
                            }.buttonStyle(.plain)
                            FocusButton(timer: planner.focus, task: task, compact: true, minutesAvailable: gap.minutes).buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

struct ProjectResumeCard: View {
    @EnvironmentObject private var planner: Planner
    let folder: String
    @State private var editing: Item?

    var body: some View {
        let record = planner.resumeDraft(for: folder)
        let hasNote = !record.deleted && !record.body.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Pick up where I left off", systemImage: "bookmark").font(.headline)
                Spacer()
                Button(hasNote ? "Edit" : "Add next step") { editing = record }.controlSize(.small)
            }
            if hasNote {
                Text(record.body).textSelection(.enabled)
                ForEach(record.links, id: \.self) { id in
                    if let linked = planner.active.first(where: { $0.id == id }) {
                        Button { planner.select(id) } label: { Label(linked.title, systemImage: linked.kind.symbol) }.buttonStyle(.link)
                    }
                }
                ForEach(record.referenceURLs ?? [], id: \.self) { url in
                    Link(destination: url) { Label(url.absoluteString, systemImage: "link").lineLimit(1) }
                }
            }
        }.padding(12).background(soft, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 22).padding(.bottom, 8)
            .sheet(item: $editing) { ResumeEditor(record: $0) }
    }
}

struct ResumeEditor: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    let record: Item
    @State private var text: String
    @State private var links: [UUID]
    @State private var addresses: String
    @State private var issue: String?

    init(record: Item) {
        self.record = record
        _text = State(initialValue: record.body)
        _links = State(initialValue: record.links)
        _addresses = State(initialValue: (record.referenceURLs ?? []).map(\.absoluteString).joined(separator: "\n"))
    }
    var body: some View {
        PlannerEditorSheet(title: record.folder, icon: "bookmark") {
            TextField("Where should you start next time?", text: $text, axis: .vertical).lineLimit(2...4)
            let candidates = planner.active.filter { $0.folder == record.folder || links.contains($0.id) }
            if !candidates.isEmpty {
                Menu("Link a task or item") {
                    ForEach(candidates) { item in
                        Button {
                            if links.contains(item.id) { links.removeAll { $0 == item.id } }
                            else { links.append(item.id) }
                        } label: { Label(item.title, systemImage: links.contains(item.id) ? "checkmark" : item.kind.symbol) }
                    }
                }.fixedSize()
            }
            ForEach(links, id: \.self) { id in
                HStack {
                    Text(planner.active.first { $0.id == id }?.title ?? "Unavailable item").lineLimit(1)
                    Spacer()
                    Button { links.removeAll { $0 == id } } label: { Image(systemName: "xmark.circle") }.accessibilityLabel("Remove linked item")
                }
            }
            TextField("Web links, one per line", text: $addresses, axis: .vertical).lineLimit(2...5)
            if let issue { Text(issue).foregroundStyle(.red) }
        } actions: {
                if record.revision > 0 && !record.deleted { Button("Clear next step") { save(text: "", links: [], addresses: "") } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(text: text, links: links, addresses: addresses) }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.plannerSheetSize(width: 455, height: 350)
    }
    private func save(text: String, links: [UUID], addresses: String) {
        do { try planner.saveResume(record, text: text, links: links, addresses: addresses); dismiss() }
        catch { issue = error.localizedDescription }
    }
}
