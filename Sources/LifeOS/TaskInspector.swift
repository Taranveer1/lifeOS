import SwiftUI

struct TaskInspector: View {
    @EnvironmentObject private var planner: Planner
    let item: Item
    @State private var subtask = ""
    @FocusState private var addingSubtask: Bool

    private var canEdit: Bool { !item.deleted && !item.readOnly }
    private var canPlan: Bool { !item.deleted && !item.completed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.title)
                            .font(.system(size: 25, weight: .bold)).tracking(-0.65)
                            .strikethrough(item.completed).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if item.priority > 0 || !item.folder.isEmpty || !item.tags.isEmpty {
                            classification
                        }
                    }
                    TaskFocusDetail(timer: planner.focus, task: item)
                    if canPlan || item.date != nil || item.plannedDay != nil || item.estimatedMinutes != nil {
                        schedule
                    }
                    if !item.body.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            sectionTitle("Notes")
                            Text(item.body).font(.body).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !item.subtasks.isEmpty || canEdit { subtaskSection }
                    additionalDetails
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 24)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button { planner.toggle(item, selectSaved: false) } label: {
                HStack(spacing: 6) {
                    Image(systemName: item.completed ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13, weight: .medium))
                    Text(item.completed ? "Completed" : item.state.rawValue).font(.system(size: 11, weight: .semibold))
                }.padding(.horizontal, 9).frame(minHeight: 27)
                    .background(soft, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!canEdit)
                .accessibilityLabel((item.completed ? "Reopen " : "Complete ") + item.title)
                .accessibilityValue(item.completed ? "Completed" : item.state.rawValue)
                .help(item.completed ? "Reopen task" : "Mark complete")
            Spacer()
            if canPlan { TopBarPinButton(item: item, compact: true) }
            if canEdit {
                ToolButton(icon: "pencil", hint: "Edit task") { planner.edit(item) }
                    .keyboardShortcut("e", modifiers: .command)
            }
            ToolButton(icon: "xmark", hint: "Close details") { planner.closeDetails() }
        }.padding(.horizontal, 20).padding(.top, 20)
    }

    private var classification: some View {
        InspectorWrap(spacing: 8) {
            if item.priority > 0 {
                let priority = item.priority < 5 ? "High" : item.priority == 5 ? "Medium" : "Low"
                HStack(spacing: 5) {
                    Image(systemName: "flag.fill").foregroundStyle(item.priority < 5 ? coral : Color.orange)
                    Text(priority + " priority")
                }
            }
            if !item.folder.isEmpty { Label(item.folder, systemImage: "folder") }
            ForEach(Array(item.tags.enumerated()), id: \.offset) { _, tag in
                Label(tag, systemImage: "number")
            }
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                sectionTitle("Schedule")
                Spacer(minLength: 4)
                if canPlan {
                    Button { planner.findTime(for: item) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar.badge.clock")
                            Text("Find time")
                        }.font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).frame(minHeight: 25)
                            .background(soft, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).help("Find time on your calendar for this task")
                }
            }
            VStack(spacing: 0) {
                property("Due", icon: "calendar") {
                    if let date = item.date {
                        let day = date.formatted(date: .abbreviated, time: .omitted)
                        if item.allDay { Text(day) }
                        else {
                            let time = date.formatted(date: .omitted, time: .shortened)
                            ViewThatFits(in: .horizontal) {
                                Text(day + " · " + time).fixedSize()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(day)
                                    Text(time).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else { Text("No due date").foregroundStyle(.secondary) }
                }
                if canPlan || item.plannedDay != nil {
                    Divider()
                    property("Day plan", icon: "sun.max") { planValue }
                }
                if canPlan || item.estimatedMinutes != nil {
                    Divider()
                    property("Estimate", icon: "hourglass") {
                        if canPlan {
                            TaskEstimatePicker(minutes: Binding(get: { item.estimatedMinutes }, set: { minutes in
                                do { try planner.setEstimate(minutes, for: item.id) } catch { planner.message = error.localizedDescription }
                            }), compact: true)
                        } else if let minutes = item.estimatedMinutes {
                            Text(plannerDuration(minutes: minutes))
                        }
                    }
                }
            }.background(alignment: .bottom) { Divider() }
        }
    }

    private func property<Value: View>(_ title: String, icon: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: icon).frame(width: 14)
                Text(title)
            }.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 0)
            value().font(.system(size: 12, weight: .medium)).multilineTextAlignment(.trailing)
        }.padding(.vertical, 4).frame(minHeight: 34)
    }

    @ViewBuilder private var planValue: some View {
        if let day = item.plannedDay {
            let isToday = day == Item.dayKey(.now)
            let label = isToday ? "Today" : plannedDateLabel(day)
            if canPlan && !(isToday && item.happens(on: .now)) {
                Menu {
                    if !isToday { Button("Plan for today") { planner.planForToday(item) } }
                    Button(isToday ? "Remove from today" : "Remove from day plan") { planner.removeFromToday(item) }
                } label: { menuValue(label) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .accessibilityLabel("Day plan, " + label).help("Change the planned day")
            } else { Text(label) }
        } else if item.happens(on: .now) {
            Text("Today").help("This task is due today")
        } else if canPlan {
            Button { planner.planForToday(item) } label: {
                Label("Plan for today", systemImage: "plus").frame(minHeight: 25).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private func plannedDateLabel(_ key: String) -> String {
        let fields = key.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3,
              let date = Calendar.current.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2])) else { return key }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private var subtaskSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                sectionTitle("Subtasks")
                Spacer()
                if !item.subtasks.isEmpty {
                    let done = item.subtasks.filter(\.done).count
                    Text("\(done) of \(item.subtasks.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("\(done) of \(item.subtasks.count) subtasks completed")
                }
            }
            ForEach(item.subtasks) { step in
                Button {
                    var next = item
                    guard let index = next.subtasks.firstIndex(where: { $0.id == step.id }) else { return }
                    next.subtasks[index].done.toggle()
                    _ = planner.save(next, original: item, destination: item.apple?.calendarID)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: step.done ? "checkmark.square.fill" : "square")
                        Text(step.title).strikethrough(step.done).fixedSize(horizontal: false, vertical: true)
                    }.foregroundStyle(step.done ? Color.secondary : ink)
                        .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!canEdit).accessibilityValue(step.done ? "Completed" : "Open")
            }
            if canEdit {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    TextField("Add a subtask…", text: $subtask).textFieldStyle(.plain)
                        .focused($addingSubtask).onSubmit(addSubtask)
                    if !subtask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(action: addSubtask) { Image(systemName: "return").frame(width: 24, height: 24) }
                            .buttonStyle(.plain).accessibilityLabel("Save subtask")
                    }
                }.padding(.horizontal, 10).frame(minHeight: 33)
                    .background(soft.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(addingSubtask ? coral : ink.opacity(0.09)) }
            }
        }
    }

    @ViewBuilder private var additionalDetails: some View {
        if let source = item.sourceName {
            Label(source, systemImage: item.readOnly ? "lock" : "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
        }
        if let url = item.meetingURL, ["https", "http"].contains(url.scheme) { Link("Join meeting", destination: url) }
        if let fields = item.properties {
            ForEach(fields.keys.sorted(), id: \.self) { key in LabeledContent(key, value: fields[key] ?? "") }
        }
        ForEach(planner.active.filter { item.links.contains($0.id) || $0.links.contains(item.id) }) { linked in
            Button { planner.select(linked.id) } label: { Label(linked.title, systemImage: "link") }.buttonStyle(.link)
        }
        ForEach(item.attachments) { file in
            Button { if let url = planner.workspace?.assets.appendingPathComponent(file.filename) { NSWorkspace.shared.open(url) } }
                label: { Label(file.name, systemImage: "paperclip") }.buttonStyle(.link)
        }
        if item.deleted {
            Button("Restore item") { planner.remove(item) }
        } else if planner.isInInbox(item) {
            Button("Remove from backlog") {
                do { try planner.markInbox(item.id, included: false) } catch { planner.message = error.localizedDescription }
            }.buttonStyle(.link).font(.caption)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func menuValue(_ title: String) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }.frame(minHeight: 25).contentShape(Rectangle())
    }

    private func addSubtask() {
        let title = subtask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, canEdit else { return }
        var next = item
        next.subtasks.append(Subtask(title: title))
        if planner.save(next, original: item, destination: item.apple?.calendarID) { subtask = "" }
    }
}

private struct InspectorWrap: SwiftUI.Layout {
    let spacing: CGFloat
    private func layout(width: CGFloat, views: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if x > 0 && x + size.width > width { x = 0; y += lineHeight + spacing; lineHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing; lineHeight = max(lineHeight, size.height)
        }
        return (CGSize(width: usedWidth, height: y + lineHeight), points)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(width: proposal.width ?? .infinity, views: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(width: bounds.width, views: subviews)
        for (view, point) in zip(subviews, result.points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
