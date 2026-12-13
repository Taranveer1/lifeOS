import SwiftUI

struct AgendaDay: Identifiable {
    let date: Date
    let items: [Item]
    var id: Date { date }

    static func nextMonth(from start: Date, items: [Item], kind: ItemKind?, includeCompleted: Bool, calendar: Calendar = .current) -> [AgendaDay] {
        let first = calendar.startOfDay(for: start)
        let candidates = items.filter { !$0.deleted && ($0.date != nil || $0.plannedDay != nil) && (kind == nil || $0.kind == kind) }
        return (0..<30).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let entries = candidates.filter { $0.isOnAgenda(on: date, calendar: calendar) && (includeCompleted || !$0.isDone(on: date, calendar: calendar)) }
            func order(_ item: Item) -> (Int, Int, String, String) {
                let group = item.kind == .event ? 0 : item.kind == .note ? 2 : 1
                var minute = -1
                if let start = item.date, item.happens(on: date, calendar: calendar), !item.allDay, item.kind != .event || start >= date {
                    minute = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
                }
                return (group, minute, item.title, item.id.uuidString)
            }
            return AgendaDay(date: date, items: entries.sorted { order($0) < order($1) })
        }
    }
}

struct UpcomingAgenda: View {
    @EnvironmentObject var planner: Planner
    let board: Bool
    @Binding var kind: ItemKind?
    @Binding var includeCompleted: Bool

    var body: some View {
        let days = AgendaDay.nextMonth(from: planner.day, items: planner.active, kind: kind, includeCompleted: includeCompleted)
        GeometryReader { geometry in
            if board {
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(days) { day in
                            VStack(alignment: .leading, spacing: 8) {
                                dayLabel(day)
                                rows(day)
                            }.frame(width: 208, alignment: .topLeading)
                                .frame(minHeight: max(80, geometry.size.height - 32), alignment: .topLeading)
                                .contentShape(Rectangle()).dropDestination(for: String.self) { ids, _ in move(ids, to: day.date) }
                        }
                    }.padding(.horizontal, 22).padding(.vertical, 12)
                }.defaultScrollAnchor(.topLeading, for: .alignment)
            } else {
                let populated = days.filter { !$0.items.isEmpty }
                if populated.isEmpty {
                    ContentUnavailableView {
                        Label("No upcoming items", systemImage: "calendar")
                    } description: {
                        Text("No scheduled items match this 30-day view.")
                    } actions: {
                        if kind != nil || !includeCompleted { Button("Clear filters") { kind = nil; includeCompleted = true }.buttonStyle(PlannerActionStyle()) }
                        else { Button("New task") { planner.createOnPage() }.buttonStyle(PlannerActionStyle(primary: true)) }
                    }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(populated) { day in
                                HStack(alignment: .top, spacing: 12) {
                                    dayLabel(day).frame(width: min(102, max(70, geometry.size.width * 0.17)), alignment: .leading)
                                    rows(day)
                                }.padding(.vertical, 11)
                                    .dropDestination(for: String.self) { ids, _ in move(ids, to: day.date) }
                                if day.id != populated.last?.id { Divider().opacity(0.55) }
                            }
                        }.padding(.horizontal, 24).padding(.top, 8)
                    }
                }
            }
        }
    }

    private func dayLabel(_ day: AgendaDay) -> some View {
        let today = Calendar.current.isDateInToday(day.date)
        return VStack(alignment: .leading, spacing: 3) {
            Text(today ? "Today" : day.date.formatted(.dateTime.weekday(.wide)))
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(today ? coral : ink)
            Text(day.date.formatted(.dateTime.month(.abbreviated).day())).font(.caption).foregroundStyle(muted)
        }.padding(.top, 3)
    }

    private func rows(_ day: AgendaDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(day.items) { item in
                ItemRow(item: item, compact: true, occurrence: day.date)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(soft.opacity(0.82), in: RoundedRectangle(cornerRadius: 9))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func move(_ ids: [String], to date: Date) {
        guard let item = planner.active.first(where: { $0.id.uuidString == ids.first }), !item.readOnly else { return }
        planner.reschedule(item, to: date, preserveHour: true)
    }
}
