import SwiftUI

struct TopBarTask {
    let id: UUID
    let title: String
    let isTimed: Bool

    static func resolve(session: FocusSession?, pinnedID: UUID?, items: [Item]) -> Self? {
        let id: UUID
        if let session {
            guard session.phase == .focus, let taskID = session.taskID else { return nil }
            id = taskID
        } else {
            guard let pinnedID else { return nil }
            id = pinnedID
        }
        let item = items.first { $0.id == id }
        if let item, item.kind != .task || item.completed || item.deleted { return nil }
        guard let title = item?.title ?? session?.title else { return nil }
        let singleLine = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return Self(id: id, title: singleLine.isEmpty ? "Untitled task" : singleLine, isTimed: session != nil)
    }
}

struct TopBarPinButton: View {
    @EnvironmentObject private var planner: Planner
    let item: Item
    var compact = false

    var body: some View {
        let pinned = planner.topBarTaskID == item.id
        let title = pinned ? "Remove from top bar" : "Show in top bar"
        let icon = pinned ? "pin.fill" : "pin"
        if compact {
            ToolButton(icon: icon, hint: title) { planner.toggleTopBarTask(item) }
                .accessibilityIdentifier("task-top-bar-toggle")
        } else {
            Button { planner.toggleTopBarTask(item) } label: { Label(title, systemImage: icon) }
        }
    }
}

struct WorkspaceToolbarCenter: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var timer: FocusTimer

    var body: some View {
        if let task = TopBarTask.resolve(session: timer.log.session, pinnedID: planner.topBarTaskID, items: planner.items) {
            let paused = task.isTimed && timer.log.session?.deadline == nil
            let state = task.isTimed ? (paused ? "Focus paused" : "Focusing") : "Pinned task"
            HStack(spacing: 6) {
                Button { planner.select(task.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: task.isTimed ? (paused ? "pause.fill" : "timer") : "pin.fill")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(coral)
                        Text(verbatim: task.title).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ink.opacity(0.92)).lineLimit(1)
                    }
                    .padding(.horizontal, 13).frame(maxWidth: .infinity, alignment: .leading).frame(height: 35)
                    .background(ink.opacity(0.09), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain)
                    .disabled(!planner.items.contains { $0.id == task.id })
                    .accessibilityLabel(task.title).accessibilityValue(state)
                    .accessibilityIdentifier("top-bar-task").help("\(state) · \(task.title)")
                ToolButton(icon: "magnifyingglass", hint: "Search and capture (⌘K)", dark: true) { planner.capture = true }
            }
        } else if !planner.showSidebar {
            Button { planner.capture = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("Search, or create anything…").lineLimit(1)
                    Spacer()
                    Text("⌘K").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(ink.opacity(0.06), in: Capsule())
                }.foregroundStyle(ink.opacity(0.48)).padding(.horizontal, 13)
                    .frame(height: 35).background(ink.opacity(0.075), in: Capsule())
            }.buttonStyle(.plain)
        }
    }
}
