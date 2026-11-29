import SwiftUI

struct EventEditor<Details: View>: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    @Binding var item: Item
    @Binding var destination: String
    let editing: Bool
    let error: String?
    let save: () -> Void
    @ViewBuilder let details: Details
    @State private var expanded = false
    @State private var zonePicker = false
    @State private var zoneSearch = ""
    @State private var timedStart: Date?
    @State private var timedDuration: TimeInterval = 3600
    @FocusState private var titleFocused: Bool

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.timeZone = item.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return cal
    }
    private var startDate: Date { item.date ?? .now }
    private var endDate: Date { item.end ?? startDate.addingTimeInterval(3600) }
    private var validRange: Bool { endDate > startDate }
    private var canSave: Bool { !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validRange && !item.readOnly }
    private var visibleEnd: Date {
        item.allDay ? calendar.startOfDay(for: max(startDate, endDate.addingTimeInterval(-1))) : endDate
    }
    private var sources: [SourceList] {
        (planner.sources[.calendar] ?? []).filter { $0.writable && planner.selectedSources[.calendar, default: []].contains($0.id) }
    }
    private var calendarName: String {
        if item.remote != nil { return item.sourceName ?? "Connected calendar" }
        return sources.first { $0.id == destination }?.title ?? (destination.isEmpty ? "LifeOS workspace" : item.sourceName ?? "Selected calendar")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                VStack(spacing: 0) {
                    Text(startDate, format: .dateTime.month(.abbreviated)).textCase(.uppercase)
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 16).background(coral)
                    Text(startDate, format: .dateTime.day()).font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white).frame(maxHeight: .infinity)
                }.frame(width: 45, height: 45).background(.white.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(editing ? "Edit event" : "New event").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.72))
                    TextField("Event title", text: $item.title, prompt: Text("Event title").foregroundStyle(.white.opacity(0.63)))
                        .font(.system(size: 24, weight: .semibold)).textFieldStyle(.plain).foregroundStyle(.white)
                        .focused($titleFocused).accessibilityLabel("Event title")
                }
                Spacer(minLength: 0)
                ToolButton(icon: "xmark", hint: "Close event editor", dark: true) { dismiss() }
                    .accessibilityIdentifier("sheet-close")
            }.padding(20).background(shell).environment(\.colorScheme, .dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    HStack {
                        Text("Schedule").font(.headline)
                        Spacer()
                        Button("All day") { setAllDay(!item.allDay) }
                            .buttonStyle(.plain).accessibilityHidden(true)
                        Toggle("All day", isOn: Binding(get: { item.allDay }, set: setAllDay))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            .accessibilityLabel("All day").accessibilityIdentifier("event-all-day")
                    }
                    HStack(spacing: 10) {
                        EventMoment(label: "Starts", date: Binding(get: { startDate }, set: setStart), allDay: item.allDay)
                        Image(systemName: "arrow.right").font(.caption.bold()).foregroundStyle(muted)
                        EventMoment(label: "Ends", date: Binding(get: { visibleEnd }, set: setEnd), allDay: item.allDay)
                    }
                    if !item.allDay {
                        HStack(spacing: 6) {
                            Text("Duration").font(.caption).foregroundStyle(muted)
                            ForEach([15, 30, 60, 90], id: \.self) { minutes in
                                let selected = abs(endDate.timeIntervalSince(startDate) - Double(minutes * 60)) < 1
                                Button { item.end = startDate.addingTimeInterval(Double(minutes * 60)) } label: {
                                    Text("\(minutes) min").font(.caption.weight(.medium))
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .foregroundStyle(selected ? ink : muted)
                                        .background(selected ? coral.opacity(0.16) : soft, in: Capsule())
                                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Label("Calendar", systemImage: "calendar").font(.callout.weight(.medium))
                        Spacer()
                        if item.remote != nil { Text(calendarName).foregroundStyle(muted) }
                        else {
                            Menu {
                                Picker("Calendar", selection: $destination) {
                                    if item.apple == nil { Text("LifeOS workspace").tag("") }
                                    if !destination.isEmpty && !sources.contains(where: { $0.id == destination }) { Text(calendarName).tag(destination) }
                                    ForEach(sources) { Text("\($0.title) · \($0.account)").tag($0.id) }
                                }
                            } label: {
                                HStack { Circle().fill(coral).frame(width: 7, height: 7); Text(calendarName); Image(systemName: "chevron.down").font(.caption2) }
                                    .padding(.horizontal, 10).padding(.vertical, 5).background(soft, in: Capsule())
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Calendar, " + calendarName)
                        }
                    }
                    TextField("Add notes…", text: $item.body, axis: .vertical).lineLimit(2...6)
                        .textFieldStyle(.plain).padding(12).background(soft.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
                        .accessibilityLabel("Event notes")
                    DisclosureGroup(isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 12) {
                            LabeledContent("Time zone") {
                                Button(calendar.timeZone.identifier.replacingOccurrences(of: "_", with: " ")) { zonePicker = true }
                                    .popover(isPresented: $zonePicker) { zoneList }
                            }
                            Picker("Alert", selection: $item.notificationMinutes) {
                                Text("None").tag(Int?.none)
                                ForEach(Array(Set([0,5,10,15,30,60,1440] + [item.notificationMinutes].compactMap { $0 })).sorted(), id: \.self) { minute in
                                    Text(minute == 0 ? "At start" : "\(minute) minutes before").tag(Optional(minute))
                                }
                            }
                            if !destination.isEmpty {
                                Picker("Repeat", selection: $item.repeatRule) {
                                    ForEach(RepeatRule.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                                }
                            }
                            Divider()
                            details
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    } label: { Text("More options").font(.callout.weight(.semibold)) }
                }.padding(.horizontal, 22).padding(.vertical, 18)
            }
            Divider()
            HStack {
                if let message = validRange ? error : "End must be after start." {
                    Text(message).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(PlannerActionStyle()).keyboardShortcut(.cancelAction)
                Button(editing ? "Save changes" : "Create event", action: save)
                    .buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(!canSave).accessibilityIdentifier("event-save")
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }.plannerSheetSize(width: 500, height: expanded ? 590 : 514).modifier(PlannerSurface())
            .environment(\.timeZone, calendar.timeZone)
            .onAppear { titleFocused = true }
    }
    private var zoneList: some View {
        VStack(alignment: .leading) {
            TextField("Find a time zone", text: $zoneSearch).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers.filter { zoneSearch.isEmpty || $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(zoneSearch) }, id: \.self) { id in
                        Button(id.replacingOccurrences(of: "_", with: " ")) {
                            if item.allDay, let zone = TimeZone(identifier: id) {
                                var newCal = calendar
                                newCal.timeZone = zone
                                let start = calendar.dateComponents([.year,.month,.day], from: startDate)
                                let end = calendar.dateComponents([.year,.month,.day], from: endDate)
                                item.date = newCal.date(from: start)
                                item.end = newCal.date(from: end)
                            }
                            item.timeZone = id; zonePicker = false; zoneSearch = ""
                        }.buttonStyle(.plain).padding(.vertical, 3)
                    }
                }
            }
        }.padding(12).frame(width: 268, height: 255)
    }
    private func setStart(_ newDate: Date) {
        if item.allDay {
            let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: startDate), to: calendar.startOfDay(for: endDate)).day ?? 1)
            let start = calendar.startOfDay(for: newDate)
            item.end = calendar.date(byAdding: .day, value: days, to: start)
            item.date = start
        } else {
            item.end = newDate.addingTimeInterval(max(60, endDate.timeIntervalSince(startDate)))
            item.date = newDate
        }
    }
    private func setEnd(_ newDate: Date) {
        item.end = item.allDay ? calendar.date(byAdding: .day, value: 1, to: max(calendar.startOfDay(for: startDate), calendar.startOfDay(for: newDate))) : newDate
    }
    private func setAllDay(_ value: Bool) {
        let start = startDate
        let last = calendar.startOfDay(for: max(start, endDate.addingTimeInterval(-1)))
        if value {
            timedStart = start
            timedDuration = max(60, endDate.timeIntervalSince(start))
            item.date = calendar.startOfDay(for: start)
            item.end = calendar.date(byAdding: .day, value: 1, to: last)
        } else {
            let time = timedStart.map { calendar.dateComponents([.hour, .minute], from: $0) }
            let restored = calendar.date(bySettingHour: time?.hour ?? 9, minute: time?.minute ?? 0, second: 0, of: start) ?? start
            item.date = restored
            let proposed = restored.addingTimeInterval(timedDuration)
            item.end = calendar.isDate(proposed.addingTimeInterval(-1), inSameDayAs: last) ? proposed :
                calendar.date(bySettingHour: calendar.component(.hour, from: proposed), minute: calendar.component(.minute, from: proposed), second: 0, of: last).map { max(restored.addingTimeInterval(60), $0) }
        }
        item.allDay = value
    }
}

private struct EventMoment: View {
    let label: String
    @Binding var date: Date
    let allDay: Bool
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack { Text(label).font(.caption.weight(.semibold)); Spacer(); Image(systemName: "chevron.down").font(.caption2) }.foregroundStyle(muted)
                if !allDay { Text(date, style: .time).font(.system(size: 22, weight: .semibold)).monospacedDigit() }
                Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                    .font(allDay ? .headline : .callout).foregroundStyle(allDay ? ink : muted)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(soft.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 12) {
                Text(label).font(.headline)
                DatePicker(label, selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                HStack {
                    if !allDay { DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute) }
                    Spacer()
                    Button("Done") { open = false }.buttonStyle(PlannerActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                }
            }.padding(15).frame(width: 270).modifier(PlannerSurface())
        }
    }
}
