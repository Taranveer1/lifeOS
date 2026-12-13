import SwiftUI
import UniformTypeIdentifiers

struct CalendarPlacement: Identifiable {
    let item: Item
    let start: Date
    let minute: Int
    let length: Int
    var lane = 0
    var lanes = 1
    var id: UUID { item.id }

    static func on(_ day: Date, items: [Item], calendar: Calendar = .current) -> [Self] {
        guard let range = calendar.dateInterval(of: .day, for: day) else { return [] }
        func wallMinute(_ date: Date) -> Int {
            calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        }
        var placements = items.compactMap { item -> Self? in
            guard !item.allDay, !item.deleted, item.happens(on: day, calendar: calendar), let date = item.date else { return nil }
            let start: Date
            if item.kind == .habit {
                start = calendar.date(bySettingHour: calendar.component(.hour, from: date), minute: calendar.component(.minute, from: date), second: 0, of: day) ?? range.start
            } else { start = max(date, range.start) }
            let minute = wallMinute(start)
            let duration = item.end?.timeIntervalSince(date) ?? 1800
            let end = min(item.kind == .habit ? start.addingTimeInterval(duration) : (item.end ?? start.addingTimeInterval(1800)), range.end)
            let endMinute = end == range.end ? 1440 : wallMinute(end)
            return Self(item: item, start: start, minute: minute, length: min(1440 - minute, item.kind == .task ? 18 : max(1, endMinute - minute)))
        }.sorted { ($0.minute, -$0.length, $0.id.uuidString) < ($1.minute, -$1.length, $1.id.uuidString) }

        var laneEnds: [Int] = []
        var groupStart = 0
        for index in placements.indices {
            let minute = placements[index].minute
            if !laneEnds.isEmpty && laneEnds.allSatisfy({ $0 <= minute }) {
                for previous in groupStart..<index { placements[previous].lanes = laneEnds.count }
                laneEnds.removeAll(keepingCapacity: true)
                groupStart = index
            }
            let lane = laneEnds.firstIndex(where: { $0 <= minute }) ?? laneEnds.count
            let end = minute + placements[index].length
            if lane == laneEnds.count { laneEnds.append(end) } else { laneEnds[lane] = end }
            placements[index].lane = lane
        }
        for index in groupStart..<placements.count { placements[index].lanes = laneEnds.count }
        return placements
    }
}

struct CalendarPage: View {
    @EnvironmentObject var planner: Planner
    var singleDay = false
    var boardSpan: Binding<Int>?
    var boardItems: [Item]?
    @AppStorage("calendar.span") private var calendarSpan = 3
    private var span: Int { boardSpan?.wrappedValue ?? (singleDay ? 1 : calendarSpan) }
    @State private var preview: Date?
    private var cal: Calendar {
        var calendar = Calendar.current
        if boardSpan != nil { calendar.firstWeekday = 2 }
        return calendar
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if singleDay && planner.visible.isEmpty && cal.isDateInToday(planner.day),
               let suggestion = planner.nextTaskToPlan(on: planner.day) {
                TodaySuggestionCard(item: suggestion).padding(.horizontal, 20)
            }
            if span == 0 { month } else { grid }
        }
    }
    private func dates(from start: Date, count: Int) -> [Date] {
        (0..<count).map { cal.date(byAdding: .day, value: $0, to: start)! }
    }
    private func entries(_ day: Date) -> [Item] { (boardItems ?? planner.active).filter { $0.isOnAgenda(on: day) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
    private func allDayEntries(on day: Date) -> [Item] {
        entries(day).filter { $0.allDay || !$0.happens(on: day) }
    }
    private var month: some View {
        let first = cal.dateInterval(of: .month, for: planner.day)!.start
        let start = cal.dateInterval(of: .weekOfYear, for: first)!.start
        return GeometryReader { proxy in
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7), spacing: 1) {
                ForEach(dates(from: start, count: 7), id: \.self) { d in Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.caption).foregroundStyle(muted) }
                ForEach(dates(from: start, count: 42), id: \.self) { d in
                    VStack(alignment: .leading, spacing: 3) {
                        Button { planner.day = d
                            if let boardSpan { boardSpan.wrappedValue = 1 }
                            else { planner.navigate(.calendar); calendarSpan = 2 } } label: {
                            Text(d.formatted(.dateTime.day())).font(.caption.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(cal.isDateInToday(d) ? .white : ink)
                                .frame(width: 23, height: 23).background(cal.isDateInToday(d) ? coral : .clear, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel(d.formatted(date: .complete, time: .omitted))
                        summary(entries(d), on: d, limit: 2)
                    }.padding(4).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: max(53,(proxy.size.height-24)/6), alignment: .topLeading)
                        .background(cal.isDate(d, equalTo: first, toGranularity: .month) ? paper : soft.opacity(0.5))
                        .overlay { Rectangle().strokeBorder(muted.opacity(0.13), lineWidth: 0.5).allowsHitTesting(false) }.dropDestination(for: String.self) { drop($0, at: d, keepTime: true, point: $1) }
                }
            }.padding(8)
        }
    }
    private var grid: some View {
        let start = span == 7 ? cal.dateInterval(of: .weekOfYear, for: planner.day)!.start : cal.startOfDay(for: planner.day)
        let days = dates(from: start, count: span)
        return VStack(spacing: 0) {
            if !singleDay || !allDayEntries(on: start).isEmpty {
                HStack(spacing: 1) {
                    Text(singleDay ? "All day" : "").font(.caption2).foregroundStyle(muted).frame(width: 48)
                    ForEach(days, id: \.self) { date in
                        VStack(alignment: singleDay ? .leading : .center, spacing: 4) {
                            if !singleDay {
                                Text(date.formatted(.dateTime.weekday(.abbreviated).day())).font(.caption.bold())
                                    .foregroundStyle(cal.isDateInToday(date) ? coral : ink)
                            }
                            summary(allDayEntries(on: date), on: date, limit: singleDay ? 4 : 3)
                        }.frame(maxWidth: .infinity, alignment: singleDay ? .leading : .center).padding(.vertical, 5)
                    }
                }
            }
            ScrollViewReader { scroll in
                ScrollView {
                    HStack(alignment: .top, spacing: 1) {
                        VStack(spacing: 0) {
                            ForEach(0..<24) { h in Text(String(format: "%02d",h)).font(.caption2).foregroundStyle(muted).frame(height: 46, alignment: .top).id(h) }
                        }.frame(width: 48)
                        ForEach(days, id: \.self) { d in dayColumn(d) }
                    }
                }.onChange(of: start, initial: true) {
                    let hour = days.contains(where: cal.isDateInToday) ? max(0, cal.component(.hour, from: .now) - 1) : 7
                    scroll.scrollTo(hour, anchor: .top)
                }
            }
        }
    }
    @ViewBuilder private func summary(_ items: [Item], on day: Date, limit: Int) -> some View {
        let shown = items.count > limit ? limit - 1 : limit
        ForEach(items.prefix(shown)) { entry in
            Button { planner.select(entry.id) } label: {
                Label(entry.title, systemImage: entry.happens(on: day) ? entry.kind.symbol : "sun.max")
                    .font(.caption2.weight(.medium)).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                    .foregroundStyle(entry.kind.tint).background(entry.kind.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
            }.buttonStyle(.plain).help(entry.happens(on: day) ? entry.title : "Planned · " + entry.title)
                .onDrag { planner.dragProvider(entry) }
                .contextMenu { calendarActions(entry, on: day) }
        }
        if items.count > limit {
            Menu("+\(items.count - shown) more") {
                ForEach(items.dropFirst(shown)) { entry in Button(entry.title) { planner.select(entry.id) } }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().font(.caption2)
        }
    }

    private func dayColumn(_ day: Date) -> some View {
        let entries = CalendarPlacement.on(day, items: entries(day), calendar: cal)
        return GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<24) { hour in
                        Rectangle().fill(Color.clear).border(.gray.opacity(0.09), width: 0.5).frame(height: 46)
                            .contentShape(Rectangle()).onTapGesture(count: 2) {
                                planner.new(boardItems == nil ? .event : .task, date: cal.date(bySettingHour: hour, minute: 0, second: 0, of: day))
                                if boardItems != nil { planner.editor?.item.folder = planner.boardList ?? "" }
                            }
                    }
                }
                ForEach(entries) { placement in
                    timelineItem(placement, day: day, columnWidth: geometry.size.width)
                }
                if cal.isDateInToday(day) {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let minute = cal.component(.hour, from: context.date) * 60 + cal.component(.minute, from: context.date)
                        Rectangle().fill(coral.opacity(0.75)).frame(height: 1)
                            .overlay(alignment: .leading) { Circle().fill(coral).frame(width: 5, height: 5) }
                            .offset(y: CGFloat(minute) / 60 * 46)
                    }.allowsHitTesting(false)
                }
                if let preview, cal.isDate(preview, inSameDayAs: day),
                   let item = planner.active.first(where: { $0.id == planner.dragItemID }) {
                    let duration = planner.bookingMinutes(for: item, block: item.kind == .event ? item : nil)
                    let minute = cal.component(.hour, from: preview) * 60 + cal.component(.minute, from: preview)
                    RoundedRectangle(cornerRadius: 5).fill(coral.opacity(0.18))
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(coral) }
                        .overlay(alignment: .topLeading) {
                            Text(preview.formatted(date: .omitted, time: .shortened) + " · " + plannerDuration(minutes: duration))
                                .font(.caption2.bold()).padding(.horizontal, 4)
                        }.frame(height: max(14, CGFloat(duration) / 60 * 46))
                        .offset(y: CGFloat(minute) / 60 * 46).allowsHitTesting(false)
                }
            }.clipped().onDrop(of: [.text], delegate: TimelineDrop(
                update: { point in preview = point.map { slot(on: day, at: $0) } },
                accept: { id, point in _ = drop([id], at: day, keepTime: false, point: point) }))
        }.frame(height: 24*46)
    }

    private func timelineItem(_ placement: CalendarPlacement, day: Date, columnWidth: CGFloat) -> some View {
        let item = placement.item
        let start = placement.start
        let width = columnWidth / CGFloat(placement.lanes)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment:.top,spacing:4) {
                Image(systemName: item.isDone(on: day) ? "checkmark.circle.fill" : item.kind == .task ? "flag" : item.workBlockFor != nil ? "timer" : item.kind.symbol)
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(item.kind.tint).frame(height:13)
                VStack(alignment:.leading,spacing:1) {
                    Text((item.kind == .task ? "Due · " : "") + item.title).font(.caption.weight(.semibold)).lineLimit(1)
                    if placement.length >= 45 { Text(start.formatted(date:.omitted,time:.shortened)).font(.caption2).foregroundStyle(muted) }
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 5).padding(.vertical, placement.length >= 30 ? 4 : 0)
            .frame(width: max(4,width-2), height: max(13, CGFloat(placement.length) / 60 * 46), alignment: .topLeading)
        .overlay(alignment: .bottom) {
            if item.kind == .event && !item.readOnly {
                Capsule().fill(.gray.opacity(0.15)).frame(height: 3).padding(.horizontal, 6)
                    .gesture(DragGesture(minimumDistance: 3).onEnded { value in
                        var edit = item
                        let change = (value.translation.height / 46 * 4).rounded() * 900
                        edit.end = max((item.date ?? start).addingTimeInterval(900), (item.end ?? start).addingTimeInterval(change))
                        _ = planner.save(edit, original: item, destination: item.apple?.calendarID)
                    })
            }
        }
            .background(item.kind == .task ? .clear : item.kind.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6)).foregroundStyle(ink)
            .contentShape(Rectangle())
            .onTapGesture { planner.select(item.id) }.onDrag { planner.dragProvider(item) }
            .contextMenu { calendarActions(item, on: day) }
            .offset(x: CGFloat(placement.lane)*width, y: CGFloat(placement.minute)/60*46)
    }

    @ViewBuilder private func calendarActions(_ item: Item, on day: Date) -> some View {
        if item.kind == .task || item.kind == .habit {
            Button(item.isDone(on: day) ? "Reopen" : "Complete") { planner.toggle(item, on: day, selectSaved: false) }
                .disabled(item.readOnly)
        }
        Button("Open details") { planner.select(item.id) }
        if item.kind == .task && !item.completed { Button("Find time…") { planner.findTime(for: item, on: day) } }
        Button("Edit…") { planner.edit(item) }.disabled(item.readOnly)
    }

    private func slot(on day: Date, at point: CGPoint) -> Date {
        let minute = min(1425, max(0, Int((point.y / 46 * 4).rounded()) * 15))
        return cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
    }

    private func drop(_ ids: [String], at day: Date, keepTime: Bool, point: CGPoint) -> Bool {
        guard let id = ids.first, let item = planner.active.first(where: { $0.id.uuidString == id }) else { return false }
        let date = keepTime ? day : slot(on: day, at: point)
        Task { await planner.dropOnCalendar(item, at: date, month: keepTime) }
        return true
    }
}

private struct TimelineDrop: DropDelegate {
    let update: (CGPoint?) -> Void
    let accept: (String, CGPoint) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { update(nil) }

    func performDrop(info: DropInfo) -> Bool {
        update(nil)
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let point = info.location
        _ = provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let id = value as? String else { return }
            DispatchQueue.main.async { accept(id, point) }
        }
        return true
    }
}
