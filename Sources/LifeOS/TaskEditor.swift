import SwiftUI

struct TaskEditor<Details: View>: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @Binding var item: Item
    @Binding var destination: String
    let editing: Bool
    let error: String?
    let save: () -> Void
    @ViewBuilder let details: Details

    @State private var expanded = false
    @State private var renaming = false
    @State private var clearedDate = false
    @State private var linkDraft = ""
    @State private var openLinks = false
    @State private var linkError = ""
    @FocusState private var titleFocused: Bool
    @FocusState private var cancelFocused: Bool

    private var calendar: Calendar {
        var calendar = Calendar.current
        if let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        return calendar
    }
    private var canSave: Bool { !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !item.readOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "checklist").font(.system(size: 20, weight: .semibold)).foregroundStyle(coral)
                    .frame(width: 42, height: 42).background(coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(editing ? "Edit task" : "New task").font(.caption.weight(.semibold)).foregroundStyle(muted)
                    if editing && !renaming {
                        Button {
                            renaming = true
                        } label: {
                            Text(item.title).font(.system(size: 24, weight: .semibold))
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain).help("Edit task name").accessibilityLabel("Edit task name, " + item.title)
                    } else {
                        TextField("Task name", text: $item.title, prompt: Text("Task name").foregroundStyle(muted)).font(.system(size: 24, weight: .semibold))
                            .textFieldStyle(.plain).foregroundStyle(ink).focused($titleFocused).accessibilityLabel("Task name").accessibilityIdentifier("task-title")
                            .onAppear { titleFocused = true }
                    }
                }
                Spacer(minLength: 0)
                ToolButton(icon: "xmark", hint: "Close task editor") { dismiss() }
                    .accessibilityIdentifier("sheet-close")
            }.padding(.horizontal, 20).padding(.vertical, 14).background(paper)
            ViewThatFits(in: .vertical) {
                formContent.fixedSize(horizontal: false, vertical: true)
                ScrollView { formContent }.scrollBounceBehavior(.basedOnSize)
            }.frame(maxHeight: .infinity, alignment: .top).background(soft.opacity(0.64))
            Divider()
            HStack {
                if !linkError.isEmpty { Text(linkError).font(.caption).foregroundStyle(.red) }
                if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                Spacer()
                Button("Cancel") { dismiss() }.focused($cancelFocused).buttonStyle(PlannerActionStyle()).keyboardShortcut(.cancelAction)
                Button(editing ? "Save changes" : "Create task") {
                    if clearedDate && item.date == nil {
                        item.notificationMinutes = nil
                        item.repeatRule = .none
                    }
                    let lines = linkDraft.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    let links = lines.compactMap { URL(string: $0) }.filter { ["http", "https"].contains($0.scheme?.lowercased()) && $0.host != nil }
                    guard links.count == lines.count else { linkError = "Enter a full http or https address on each line."; return }
                    item.referenceURLs = links.isEmpty ? nil : links
                    planner.defaults.set(openLinks ? links.map(\.absoluteString) : [], forKey: "focus.links." + item.id.uuidString)
                    save()
                }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(!canSave).accessibilityIdentifier("task-save")
            }.padding(.horizontal, 20).padding(.vertical, 13)
        }.plannerSheetSize(width: 502, height: expanded ? 710 : 630).modifier(PlannerSurface())
            .environment(\.timeZone, calendar.timeZone).onAppear {
                if editing { cancelFocused = true }
                linkDraft = (item.referenceURLs ?? []).map(\.absoluteString).joined(separator: "\n")
                openLinks = !(planner.defaults.stringArray(forKey: "focus.links." + item.id.uuidString) ?? []).isEmpty
            }
    }

    private var formContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 11) {
                TaskDueControls(date: $item.date, allDay: $item.allDay, clearedDate: $clearedDate, repeatRule: $item.repeatRule, supportsRepeat: item.remote == nil, calendar: calendar)
                if clearedDate && item.date == nil && item.notificationMinutes != nil {
                    Text("Saving without a date also clears the alert.")
                        .font(.caption).foregroundStyle(muted)
                }
                if !item.completed && !item.happens(on: planner.taskPlanningDate) {
                    Divider()
                    planningToggle
                }
            }
            .padding(14).background(paper, in: RoundedRectangle(cornerRadius: 12))
            TaskEstimateControls(minutes: $item.estimatedMinutes).plannerCard()
            Picker("Task list", selection: $item.folder) {
                Text("Unfiled").tag("")
                ForEach(Array(Set(planner.folderNames + [item.folder])).filter { !$0.isEmpty }.sorted(), id: \.self) { name in Text(name).tag(name) }
            }.onChange(of: item.folder) { _, name in
                if item.apple == nil && planner.sharedLists.contains(where: { $0.name == name }) { destination = "" }
            }
            if item.remote != nil, let source = item.sourceName {
                Label(source, systemImage: "arrow.triangle.2.circlepath").foregroundStyle(muted)
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Notes", systemImage: "note.text").font(.callout.weight(.semibold))
                TextField("Add notes…", text: $item.body, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(2...6)
                    .accessibilityLabel("Task notes")
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(paper, in: RoundedRectangle(cornerRadius: 12))
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    if item.date != nil {
                        Picker("Alert", selection: $item.notificationMinutes) {
                            Text("None").tag(Int?.none)
                            ForEach(Array(Set([0,5,10,15,30,60,1440] + [item.notificationMinutes].compactMap { $0 })).sorted(), id: \.self) { minute in
                                Text(minute == 0 ? "When due" : "\(plannerDuration(minutes: minute)) before").tag(Optional(minute))
                            }
                        }
                    }
                    TextField("Task links, one URL per line", text: $linkDraft, axis: .vertical).lineLimit(1...4)
                    if !linkDraft.isEmpty { Toggle("Open these links when focus starts on this Mac", isOn: $openLinks) }
                    Picker("Priority", selection: $item.priority) {
                        ForEach(Array(Set([0, 1, 5, 9, item.priority])).sorted(), id: \.self) { priority in
                            Text(priority == 0 ? "None" : priority <= 4 ? "High" : priority == 5 ? "Medium" : "Low").tag(priority)
                        }
                    }
                    Picker("Status", selection: $item.state) {
                        ForEach(TaskState.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Divider()
                    details
                }.padding(.vertical, 10)
            } label: { Text("More options").font(.callout.weight(.semibold)) }
            .accessibilityIdentifier("task-options")
        }.padding(.horizontal, 20).padding(.vertical, 10)
    }

    private var planningToggle: some View {
        let date = planner.taskPlanningDate
        let key = Item.dayKey(date)
        let label = Calendar.current.isDateInToday(date) ? "Plan for today" : "Plan for " + date.formatted(.dateTime.month(.abbreviated).day())
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { item.plannedDay == key }, set: { on in
                item.plannedDay = on ? key : nil
            })) {
                Label(label, systemImage: "sun.max")
                    .font(.callout.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).controlSize(.small).accessibilityIdentifier("task-plan-day")
            if let otherDay = item.plannedDay, otherDay != key {
                Text("Currently planned for " + otherDay).font(.caption).foregroundStyle(muted)
            }
        }
    }

}
