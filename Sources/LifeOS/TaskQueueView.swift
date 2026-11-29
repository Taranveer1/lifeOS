import SwiftUI

struct TaskQueueView: View {
    @EnvironmentObject private var planner: Planner
    @Binding var position: UUID?
    @Binding var draft: String

    private enum Focus: Hashable { case capture, task(UUID) }
    @FocusState private var focus: Focus?

    private var focusedTaskID: UUID? {
        if case .task(let id) = focus { return id }
        return nil
    }

    var body: some View {
        let groups = planner.queueGroups(on: planner.day)
        let tasks = groups.flatMap(\.items)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Task queue").font(.system(size: 20, weight: .bold)).tracking(-0.6)
                Spacer()
                ToolButton(icon: "xmark", hint: "Close task queue") { planner.closeRail() }
            }.padding(.horizontal, 16).padding(.vertical, 14)
            HStack {
                Image(systemName: "plus").foregroundStyle(coral)
                TextField("Capture a task…", text: $draft).textFieldStyle(.plain).onSubmit {
                    guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    do { _ = try planner.addInboxTask(draft); draft = "" }
                    catch { planner.message = error.localizedDescription }
                }.focused($focus, equals: .capture).accessibilityIdentifier("queue-capture")
                .onKeyPress(.downArrow) {
                    guard let first = tasks.first else { return .ignored }
                    focus = .task(first.id)
                    return .handled
                }
            }.padding(9).background(soft, in: RoundedRectangle(cornerRadius: 9)).padding(.horizontal, 14)
            if groups.isEmpty {
                ContentUnavailableView("No tasks to schedule", systemImage: "checkmark.circle")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(groups, id: \.title) { group in
                            Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(muted)
                                .padding(.top, 12).accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { item in
                                HStack(spacing: 6) {
                                    Button { planner.select(item.id) } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.title).font(.callout.weight(.medium)).lineLimit(2)
                                            HStack {
                                                if let date = item.date {
                                                    Text("Due " + date.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened))
                                                }
                                                if let duration = item.estimatedMinutes { Text("\(duration) min") }
                                            }.font(.caption).foregroundStyle(muted)
                                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain).focused($focus, equals: .task(item.id))
                                    .onKeyPress(keys: [.return]) { press in
                                        if press.modifiers.contains(.command) { planner.findTime(for: item, on: planner.day) }
                                        else { planner.select(item.id) }
                                        return .handled
                                    }
                                    .onMoveCommand { direction in
                                        guard let index = tasks.firstIndex(where: { $0.id == item.id }) else { return }
                                        if direction == .up { focus = index == 0 ? .capture : .task(tasks[index - 1].id) }
                                        if direction == .down && index + 1 < tasks.count { focus = .task(tasks[index + 1].id) }
                                    }
                                    .onDrag { planner.dragProvider(item) }
                                    .help("Drag onto a time, or press ⌘Return to find time")
                                    .accessibilityIdentifier("queue-task-" + item.id.uuidString)
                                    ToolButton(icon: "calendar.badge.clock", hint: "Find time for " + item.title) {
                                        planner.findTime(for: item, on: planner.day)
                                    }
                                    .accessibilityIdentifier("queue-schedule-" + item.id.uuidString)
                                }.padding(.vertical, 6).id(item.id)
                                Divider()
                            }
                        }
                    }.scrollTargetLayout().padding(.horizontal, 16)
                }.scrollPosition(id: $position, anchor: .top)
            }
        }.onChange(of: focusedTaskID, initial: true) { _, id in planner.focusedQueueTaskID = id }
    }
}

extension Planner {
    func dragProvider(_ item: Item) -> NSItemProvider {
        dragItemID = item.id
        return NSItemProvider(object: item.id.uuidString as NSString)
    }
}
