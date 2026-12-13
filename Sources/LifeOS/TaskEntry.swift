import SwiftUI

extension Planner {
    func taskFromEntry(_ input: String, now: Date = .now) -> Item {
        let parsed = CaptureParser.parse(input, now: now)
        let day = parsed.date ?? now
        return Item(kind: .task, title: parsed.title, date: parsed.hasTime ? day : Calendar.current.startOfDay(for: day), allDay: !parsed.hasTime, tags: parsed.tags)
    }
}

struct TaskEntryBar: View {
    @EnvironmentObject private var planner: Planner
    @State private var text = ""
    @State private var detailDraftID: UUID?
    @State private var receiptID: UUID?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: "plus").foregroundStyle(coral)
                TextField("Add a task for today…", text: $text).textFieldStyle(.plain)
                    .focused($focused).onSubmit(add)
                    .accessibilityIdentifier("tasks-quick-title")
                    .help("You can include a date and time, such as tomorrow at 3 pm")
                Button {
                    let item = planner.taskFromEntry(text)
                    detailDraftID = item.id
                    planner.editor = Editor(item: item)
                } label: { Label("Schedule…", systemImage: "calendar") }
                    .buttonStyle(.plain).foregroundStyle(muted).fixedSize()
                    .accessibilityIdentifier("tasks-schedule")
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add", action: add).buttonStyle(PlannerActionStyle(primary: true)).controlSize(.small)
                }
            }.padding(.horizontal, 12).frame(height: 41)
                .background(soft, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focused ? coral.opacity(0.6) : .clear))
            if let receiptID, let item = planner.active.first(where: { $0.id == receiptID }) {
                let filteredOut = !planner.matches(item, planner.search)
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").foregroundStyle(coral)
                    Text(filteredOut ? "Task saved outside this filter." : "Added “" + item.title + "”")
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button(filteredOut ? "Clear filter" : "Open") {
                        if filteredOut { planner.search = ""; self.receiptID = nil }
                        else { planner.select(item.id) }
                    }.buttonStyle(.link)
                }.font(.caption).foregroundStyle(muted)
            }
        }.padding(.horizontal, 22).padding(.bottom, 9)
        .onChange(of: planner.lastCreatedTaskID) { _, id in
            if detailDraftID == id { text = ""; detailDraftID = nil }
            receiptID = id
        }
        .task(id: receiptID) {
            guard let id = receiptID, let item = planner.active.first(where: { $0.id == id }),
                  planner.matches(item, planner.search) else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { receiptID = nil }
        }
    }

    private func add() {
        let item = planner.taskFromEntry(text)
        guard !item.title.isEmpty else {
            if !text.isEmpty { planner.message = "Give the task a name." }
            return
        }
        if planner.save(item, original: nil, destination: planner.destination(for: .task)) {
            text = ""
            focused = true
        }
    }
}

struct BacklogEntry: View {
    @EnvironmentObject private var planner: Planner
    @Binding var text: String
    var autofocus: Bool
    var placeholder = "Task name"
    var folder = ""
    var lane: PlanningLane = .backlog
    var boardCapture = false
    @State private var minutes: Int?
    @State private var due: Date?
    @State private var allDay = true
    @State private var cleared = false
    @State private var repeatRule = RepeatRule.none
    @StateObject private var dictation = TaskDictation()
    var saved: (Item) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                if boardCapture { Image(systemName: "plus.circle.fill").foregroundStyle(coral).font(.title3) }
                TextField(placeholder, text: $text).textFieldStyle(.plain).font(.system(size: 13))
                    .focused($focused).onSubmit(add)
                    .accessibilityIdentifier(boardCapture ? "board-backlog-input" : "task-entry-input")
                Button {
                    if dictation.listening { dictation.stop() }
                    else {
                        let prefix = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task { await dictation.start { words in
                            text = prefix.isEmpty ? words : prefix + " " + words
                        } onError: { planner.message = $0 } }
                    }
                } label: { Image(systemName: dictation.listening ? "stop.circle.fill" : "mic") }
                    .buttonStyle(.plain).accessibilityLabel(dictation.listening ? "Stop dictation" : "Dictate task")
                if boardCapture && text.isEmpty {
                    Text("⌘N").font(.caption.monospaced()).foregroundStyle(muted).accessibilityHidden(true)
                } else {
                    Button("Add", action: add).buttonStyle(PlannerActionStyle(primary: true))
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(.horizontal, boardCapture ? 12 : 8).frame(height: boardCapture ? 40 : 34).background(boardCapture ? ink.opacity(0.035) : soft, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? coral.opacity(0.65) : ink.opacity(0.12)).allowsHitTesting(false) }
            TaskCaptureMetadata(minutes: $minutes, date: $due, allDay: $allDay, clearedDate: $cleared, repeatRule: $repeatRule)
        }
            .onChange(of: planner.backlogCapture, initial: true) { _, requested in
                if boardCapture && requested { focused = true; planner.backlogCapture = false }
            }
            .onAppear { if autofocus { focused = true } }
            .onDisappear { dictation.stop() }
    }

    private func add() {
        do {
            let task = try planner.captureBoardTask(text, folder: folder, lane: lane, minutes: minutes, due: due, allDay: allDay, clearDue: cleared, repeatRule: repeatRule)
            dictation.stop()
            text = ""
            focused = true
            minutes = nil; due = nil; allDay = true; cleared = false; repeatRule = .none
            saved(task)
        } catch { planner.message = error.localizedDescription }
    }
}

struct LaneTaskComposer: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    let lane: PlanningLane
    let folder: String
    let saved: (Item) -> Void
    @State private var title = ""
    @State private var minutes: Int?
    @State private var due: Date?
    @State private var allDay = true
    @State private var cleared = false
    @State private var repeatRule = RepeatRule.none
    @State private var notes = ""
    @State private var error = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(lane.rawValue).font(.caption.weight(.semibold)).foregroundStyle(muted)
            TextField("Task name", text: $title).textFieldStyle(.plain).font(.title3).focused($focused).onSubmit(save)
            TaskEstimateControls(minutes: $minutes)
            Divider()
            TaskDueControls(date: $due, allDay: $allDay, clearedDate: $cleared, repeatRule: $repeatRule)
            Divider()
            TextField("Add notes…", text: $notes, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add task", action: save).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(16).frame(width: 340).onAppear { focused = true }
    }

    private func save() {
        do { saved(try planner.captureBoardTask(title, folder: folder, lane: lane, minutes: minutes, notes: notes, due: due, allDay: allDay, clearDue: cleared, repeatRule: repeatRule)) }
        catch { self.error = error.localizedDescription }
    }
}
