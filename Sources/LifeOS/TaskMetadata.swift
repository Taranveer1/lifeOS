import SwiftUI

struct TaskDueControls: View {
    @Binding var date: Date?
    @Binding var allDay: Bool
    @Binding var clearedDate: Bool
    @Binding var repeatRule: RepeatRule
    var supportsRepeat = true
    var calendar = Calendar.current
    @State private var pickingDay = false
    @State private var customDay = Date.now
    @State private var lastTime: Date?
    private var hasTime: Bool { date != nil && !allDay }
    private var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: .now) ?? .now }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Due date", systemImage: "calendar").font(.callout.weight(.semibold))
                HStack(spacing: 6) {
                    dayButton("Today", "task-date-today", selected: date.map(calendar.isDateInToday) == true) { setDay(.now) }
                    dayButton("Tomorrow", "task-date-tomorrow", selected: date.map(calendar.isDateInTomorrow) == true) { setDay(tomorrow) }
                    dayButton(customDayLabel, "task-date-custom", selected: hasCustomDay) {
                        customDay = date ?? .now
                        pickingDay = true
                    }.popover(isPresented: $pickingDay) {
                        VStack(alignment: .trailing, spacing: 8) {
                            DatePicker("Due date", selection: $customDay, displayedComponents: .date)
                                .labelsHidden().datePickerStyle(.graphical).accessibilityLabel("Choose due date")
                            Button("Set date") { setDay(customDay); pickingDay = false }
                                .buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                        }.padding(12).modifier(PlannerSurface()).environment(\.timeZone, calendar.timeZone)
                    }
                    dayButton("No date", "task-date-none", selected: date == nil) {
                        clearedDate = true
                        if hasTime { lastTime = date }
                        date = nil
                        repeatRule = .none
                        allDay = false
                    }
                }
            }
            HStack {
                Label("Time", systemImage: "clock").font(.callout.weight(.semibold))
                Spacer()
                if let currentDate = date, hasTime {
                    DatePicker("Due time", selection: Binding(get: { currentDate }, set: { date = $0 }), displayedComponents: .hourAndMinute)
                        .labelsHidden().accessibilityLabel("Due time").accessibilityIdentifier("task-time")
                    Button {
                        lastTime = currentDate
                        allDay = true
                        date = calendar.startOfDay(for: currentDate)
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(muted) }
                        .buttonStyle(.plain).help("Remove time").accessibilityLabel("Remove time").accessibilityIdentifier("task-remove-time")
                } else {
                    Button("Add time", action: addTime).buttonStyle(.borderless).accessibilityIdentifier("task-add-time")
                }
            }
            if supportsRepeat {
                HStack {
                    Label("Repeat", systemImage: "repeat").font(.callout.weight(.semibold))
                    Spacer()
                    Picker("Repeat", selection: Binding(get: { repeatRule }, set: { rule in
                        repeatRule = rule
                        if rule != .none && date == nil { setDay(.now) }
                    })) {
                        ForEach(RepeatRule.allCases, id: \.self) { rule in
                            Text(rule == .none ? "Never" : rule.rawValue.capitalized).tag(rule)
                        }
                    }.labelsHidden().fixedSize().accessibilityIdentifier("task-repeat")
                }
            }
        }
    }
    private var hasCustomDay: Bool {
        guard let date else { return false }
        return !calendar.isDateInToday(date) && !calendar.isDateInTomorrow(date)
    }
    private var customDayLabel: String {
        guard hasCustomDay, let date = date else { return "Pick date" }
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
        if let current = date, hasTime {
            let components = calendar.dateComponents([.hour, .minute, .second], from: current)
            date = calendar.date(bySettingHour: components.hour ?? 0, minute: components.minute ?? 0, second: components.second ?? 0, of: day)
        } else {
            date = calendar.startOfDay(for: day)
            allDay = true
        }
    }
    private func addTime() {
        let now = Date.now
        let day = date ?? now
        let suggestion: Date
        if let lastTime { suggestion = lastTime }
        else if calendar.isDate(day, inSameDayAs: now) {
            let nextHour = calendar.dateInterval(of: .hour, for: now)?.end ?? now
            suggestion = calendar.isDate(nextHour, inSameDayAs: day) ? nextHour : now
        } else { suggestion = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day }
        let parts = calendar.dateComponents([.hour, .minute], from: suggestion)
        date = calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: day)
        allDay = false
    }
}

struct TaskEstimateControls: View {
    @Binding var minutes: Int?
    @State private var custom = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Estimate", systemImage: "clock").font(.callout.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], spacing: 6) {
                ForEach([15, 30, 60, 90, 120], id: \.self) { value in
                    Button { minutes = value; custom = "" } label: { Text(plannerDuration(minutes: value)).lineLimit(1).fixedSize() }
                        .buttonStyle(PlannerActionStyle(primary: minutes == value))
                        .accessibilityIdentifier("estimate-\(value)")
                }
            }
            HStack {
                TextField("Custom minutes", text: Binding(get: { custom }, set: { text in
                    if text.isEmpty { custom = ""; minutes = nil }
                    else if text.allSatisfy(\.isNumber), let value = Int(text), value > 0 {
                        custom = text
                        minutes = value
                    }
                }))
                    .accessibilityLabel("Custom estimate in minutes")
                Button("Clear") { minutes = nil; custom = "" }.disabled(minutes == nil && custom.isEmpty)
            }
        }.onAppear { if let minutes, ![15,30,60,90,120].contains(minutes) { custom = String(minutes) } }
    }
}

struct TaskCaptureMetadata: View {
    @Binding var minutes: Int?
    @Binding var date: Date?
    @Binding var allDay: Bool
    @Binding var clearedDate: Bool
    @Binding var repeatRule: RepeatRule
    @State private var showEstimate = false
    @State private var showDate = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { controls }.fixedSize()
            VStack(alignment: .leading, spacing: 4) { controls }
        }.controlSize(.small)
    }

    @ViewBuilder private var controls: some View {
        Button { showEstimate.toggle() } label: {
            Label(minutes.map(plannerDuration(minutes:)) ?? "Estimate", systemImage: "clock")
        }.popover(isPresented: $showEstimate) {
            TaskEstimateControls(minutes: $minutes).padding(14).frame(width: 310).modifier(PlannerSurface())
        }
        Button { showDate.toggle() } label: {
            Label(date.map { $0.formatted(date: .abbreviated, time: allDay ? .omitted : .shortened) } ?? "Due date", systemImage: repeatRule == .none ? "calendar" : "repeat")
        }.popover(isPresented: $showDate) {
            TaskDueControls(date: $date, allDay: $allDay, clearedDate: $clearedDate, repeatRule: $repeatRule)
                .padding(14).frame(width: 350).modifier(PlannerSurface())
        }
    }
}
