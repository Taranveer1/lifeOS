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
    @State private var pickingDay = false
    @State private var customDay = Date.now
    @State private var lastTime: Date?
    @State private var clearedDate = false
    @FocusState private var titleFocused: Bool

    private var calendar: Calendar {
        var calendar = Calendar.current
        if let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        return calendar
    }
    private var hasTime: Bool { item.date != nil && !item.allDay }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: .now) ?? .now }
    private var lists: [SourceList] {
        (planner.sources[.reminders] ?? []).filter { $0.writable && planner.selectedSources[.reminders, default: []].contains($0.id) }
    }
    private var canSave: Bool { !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !item.readOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "checklist").font(.system(size: 20, weight: .semibold)).foregroundStyle(coral)
                    .frame(width: 42, height: 42).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(editing ? "Edit task" : "New task").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.68))
                    TextField("Task name", text: $item.title, prompt: Text("Task name").foregroundStyle(.white.opacity(0.63))).font(.system(size: 24, weight: .semibold))
                        .textFieldStyle(.plain).foregroundStyle(.white).focused($titleFocused).accessibilityLabel("Task name").accessibilityIdentifier("task-title")
                }
                ToolButton(icon: "xmark", hint: "Close task editor", dark: true) { dismiss() }
                    .accessibilityIdentifier("sheet-close")
            }.padding(20).background(shell).environment(\.colorScheme, .dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    VStack(alignment: .leading, spacing: 11) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Due date", systemImage: "calendar").font(.callout.weight(.semibold))
                            HStack(spacing: 6) {
                                dayButton("Today", "task-date-today", selected: item.date.map(calendar.isDateInToday) == true) { setDay(.now) }
                                dayButton("Tomorrow", "task-date-tomorrow", selected: item.date.map(calendar.isDateInTomorrow) == true) { setDay(tomorrow) }
                                dayButton(customDayLabel, "task-date-custom", selected: hasCustomDay) {
                                    customDay = item.date ?? .now
                                    pickingDay = true
                                }.popover(isPresented: $pickingDay) {
                                    VStack(alignment: .trailing, spacing: 8) {
                                        DatePicker("Due date", selection: $customDay, displayedComponents: .date)
                                            .labelsHidden().datePickerStyle(.graphical).accessibilityLabel("Choose due date")
                                        Button("Set date") { setDay(customDay); pickingDay = false }
                                            .buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                                    }.padding(12).modifier(PlannerSurface()).environment(\.timeZone, calendar.timeZone)
                                }
                                dayButton("No date", "task-date-none", selected: item.date == nil) {
                                    if item.date != nil { clearedDate = true }
                                    if hasTime { lastTime = item.date }
                                    item.date = nil
                                    item.allDay = false
                                    item.plannedDay = nil
                                }
                            }
                        }
                        HStack {
                            Label("Time", systemImage: "clock").font(.callout.weight(.semibold))
                            Spacer()
                            if let date = item.date, hasTime {
                                DatePicker("Due time", selection: Binding(get: { date }, set: { item.date = $0 }), displayedComponents: .hourAndMinute)
                                    .labelsHidden().accessibilityLabel("Due time").accessibilityIdentifier("task-time")
                                Button {
                                    lastTime = date
                                    item.allDay = true
                                    item.date = calendar.startOfDay(for: date)
                                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(muted) }
                                    .buttonStyle(.plain).help("Remove time").accessibilityLabel("Remove time").accessibilityIdentifier("task-remove-time")
                            } else {
                                Button("Add time", action: addTime).buttonStyle(.borderless).accessibilityIdentifier("task-add-time")
                            }
                        }
                        if clearedDate && item.date == nil && (item.notificationMinutes != nil || item.repeatRule != .none) {
                            Text("Saving without a date also clears the alert and repeat settings.")
                                .font(.caption).foregroundStyle(muted)
                        }
                        if !item.completed && !item.happens(on: planner.taskPlanningDate) {
                            Divider()
                            planningToggle
                        }
                    }
                    .padding(14).background(paper, in: RoundedRectangle(cornerRadius: 12))
                    HStack {
                        Label("List", systemImage: "list.bullet").font(.callout.weight(.semibold))
                        Spacer()
                        if item.remote != nil {
                            Text(item.sourceName ?? "Connected list").foregroundStyle(muted)
                        } else {
                            Picker("Reminder list", selection: $destination) {
                                if item.apple == nil { Text("LifeOS workspace").tag("") }
                                if !destination.isEmpty && !lists.contains(where: { $0.id == destination }) {
                                    Text(item.sourceName ?? "Selected reminder list").tag(destination)
                                }
                                ForEach(lists) { list in Text("\(list.title) · \(list.account)").tag(list.id) }
                            }.labelsHidden().frame(maxWidth: 260, alignment: .trailing)
                                .accessibilityLabel("Reminder list").accessibilityIdentifier("task-destination")
                        }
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
                                        Text(minute == 0 ? "When due" : "\(minute) minutes before").tag(Optional(minute))
                                    }
                                }
                                if !destination.isEmpty || item.repeatRule != .none {
                                    Picker("Repeat", selection: $item.repeatRule) {
                                        ForEach(RepeatRule.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                                    }
                                }
                            }
                            TaskEstimatePicker(minutes: $item.estimatedMinutes)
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
                }.padding(.horizontal, 20).padding(.vertical, 16)
            }.background(soft.opacity(0.64))
            Divider()
            HStack {
                if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(PlannerActionStyle()).keyboardShortcut(.cancelAction)
                Button(editing ? "Save changes" : "Create task") {
                    if clearedDate && item.date == nil {
                        item.notificationMinutes = nil
                        item.repeatRule = .none
                    }
                    save()
                }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(!canSave).accessibilityIdentifier("task-save")
            }.padding(.horizontal, 20).padding(.vertical, 13)
        }.plannerSheetSize(width: 502, height: expanded ? 610 : 490).modifier(PlannerSurface())
            .environment(\.timeZone, calendar.timeZone).onAppear { titleFocused = true }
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

    private var hasCustomDay: Bool {
        guard let date = item.date else { return false }
        return !calendar.isDateInToday(date) && !calendar.isDateInTomorrow(date)
    }
    private var customDayLabel: String {
        guard hasCustomDay, let date = item.date else { return "Choose date…" }
        return date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated).day())
    }
    private func dayButton(_ label: String, _ identifier: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.callout.weight(.medium)).lineLimit(1)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .foregroundStyle(selected ? ink : muted)
                .background(selected ? coral.opacity(0.16) : soft, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier(identifier)
    }
    private func setDay(_ day: Date) {
        if let date = item.date, hasTime {
            let components = calendar.dateComponents([.hour, .minute, .second], from: date)
            item.date = calendar.date(bySettingHour: components.hour ?? 0, minute: components.minute ?? 0, second: components.second ?? 0, of: day)
        } else {
            item.date = calendar.startOfDay(for: day)
            item.allDay = true
        }
    }
    private func addTime() {
        let now = Date.now
        let day = item.date ?? now
        let suggestion: Date
        if let lastTime { suggestion = lastTime }
        else if calendar.isDate(day, inSameDayAs: now) {
            let nextHour = calendar.dateInterval(of: .hour, for: now)?.end ?? now
            suggestion = calendar.isDate(nextHour, inSameDayAs: day) ? nextHour : now
        } else { suggestion = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day }
        let parts = calendar.dateComponents([.hour, .minute], from: suggestion)
        item.date = calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: day)
        item.allDay = false
    }
}
