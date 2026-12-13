import SwiftUI
import Charts
import UniformTypeIdentifiers

struct FocusReports: View {
    @EnvironmentObject private var planner: Planner
    @ObservedObject var timer: FocusTimer
    @State private var days = 7
    @State private var tab = "Overview"
    @State private var showWork = true
    @State private var showBreaks = true
    @State private var showTotal = true
    @State private var folder: String?
    @State private var customStart = Calendar.current.startOfDay(for: .now)
    @State private var customEnd = Date.now
    private let cal = Calendar.current

    var body: some View {
        let start = days == 0 ? cal.startOfDay(for: customStart) : cal.date(byAdding: .day, value: 1 - days, to: cal.startOfDay(for: Date.now))!
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: days == 0 ? customEnd : .now))!
        let items = (planner.active + planner.archivedItems).filter { $0.kind == .task && (folder == nil || $0.folder == folder) }
        let ids = Set(items.map(\.id))
        let listSessions = (timer.log.sessions ?? []).filter { folder == nil || $0.taskID.map(ids.contains) == true }
        let sessions = listSessions.filter { $0.started >= start && $0.started < end }
        let completed = items.filter { $0.completed && $0.completedAt.map { $0 >= start && $0 < end } == true }
        let work = sessions.filter { $0.phase == .focus }
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { reportTabs; Spacer(); filters }
                VStack(alignment: .leading, spacing: 8) { reportTabs; filters }
            }
            if days == 0 {
                HStack {
                    DatePicker("From", selection: $customStart, in: ...customEnd, displayedComponents: .date)
                    DatePicker("Through", selection: $customEnd, in: customStart..., displayedComponents: .date)
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if tab == "Overview" {
                        let byDay = Dictionary(grouping: work) { cal.startOfDay(for: $0.started) }.mapValues { $0.reduce(0) { $0 + $1.seconds } }
                        HStack(spacing: 10) {
                            metric("Tasks completed", String(completed.count))
                            metric("Focused time", duration(work.reduce(0) { $0 + $1.seconds }))
                            metric("Active days", String(byDay.count))
                        }
                        dailyChart(sessions: sessions, start: start, end: end)
                        let yearEnd = cal.startOfDay(for: Date.now)
                        let yearStart = cal.date(byAdding: .day, value: -364, to: yearEnd) ?? yearEnd
                        let yearWork = listSessions.filter { $0.phase == .focus && $0.started >= yearStart }
                        let yearTotals = Dictionary(grouping: yearWork) { cal.startOfDay(for: $0.started) }.mapValues { $0.reduce(0) { $0 + $1.seconds } }
                        activityCalendar(first: yearStart, last: yearEnd, totals: yearTotals)
                        let listByID = Dictionary(items.map { ($0.id, $0.folder) }, uniquingKeysWith: { first, _ in first })
                        let byList = Dictionary(grouping: work) { session in
                            session.taskID.flatMap { listByID[$0] }.flatMap { $0.isEmpty ? nil : $0 } ?? "Unfiled"
                        }.mapValues { $0.reduce(0) { $0 + $1.seconds } }
                        if !byList.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Time by list").font(.headline)
                                ForEach(byList.keys.sorted { (byList[$0] ?? 0) > (byList[$1] ?? 0) }, id: \.self) { name in
                                    LabeledContent(name, value: duration(byList[name] ?? 0))
                                }
                            }.plannerCard()
                        }
                        let estimated = completed.compactMap { task -> Double? in
                            guard let minutes = task.estimatedMinutes, minutes > 0, let seconds = timer.log.seconds[task.id] else { return nil }
                            return seconds / (Double(minutes) * 60)
                        }
                        if !estimated.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                            Text("Planning accuracy").font(.headline)
                            LabeledContent("Under estimate", value: String(estimated.filter { $0 < 0.9 }.count))
                            LabeledContent("Within 10%", value: String(estimated.filter { (0.9...1.1).contains($0) }.count))
                            LabeledContent("Over estimate", value: String(estimated.filter { $0 > 1.1 }.count))
                            }.plannerCard()
                        }
                        if !work.isEmpty {
                            let totals = Dictionary(grouping: work, by: { cal.component(.hour, from: $0.started) })
                                .mapValues { $0.reduce(0) { $0 + $1.seconds } }
                            if let best = totals.max(by: { $0.value < $1.value }),
                               let hour = cal.date(bySettingHour: best.key, minute: 0, second: 0, of: start) {
                                LabeledContent("Most productive starting hour", value: hour.formatted(.dateTime.hour()))
                            }
                        }
                        if !completed.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Done tasks").font(.headline)
                                ForEach(completed.sorted { ($0.completedAt ?? $0.modified) > ($1.completedAt ?? $1.modified) }) { task in
                                    HStack { Label(task.title, systemImage: "checkmark.circle"); Spacer(); Text(task.folder).foregroundStyle(muted) }
                                }
                            }.plannerCard()
                        }
                    } else if tab == "Sessions" {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Session history").font(.headline)
                                Spacer()
                                if !sessions.isEmpty { Button("Export sessions…") { export(sessions) } }
                            }
                            if sessions.isEmpty { Text("No sessions recorded in this period.").foregroundStyle(muted) }
                            ForEach(sessions.sorted { $0.started > $1.started }) { session in
                                Divider()
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(session.title).lineLimit(2)
                                        Text(session.started.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(muted)
                                    }
                                    Spacer()
                                    Text(session.phase.rawValue.capitalized).foregroundStyle(muted)
                                    Text(duration(session.seconds)).monospacedDigit().frame(minWidth: 68, alignment: .trailing)
                                }.font(.callout)
                            }
                        }.plannerCard()
                    } else {
                        let activeDays = Set(work.map { cal.startOfDay(for: $0.started) })
                        metric("Days with a focus session", String(activeDays.count))
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Focus by weekday").font(.headline)
                            if work.isEmpty { Text("No focus time recorded in this period.").foregroundStyle(muted) }
                            else {
                                let totals = Dictionary(grouping: work) { cal.component(.weekday, from: $0.started) }
                                    .mapValues { $0.reduce(0) { $0 + $1.seconds } }
                                ForEach(0..<7) { offset in
                                    let weekday = (cal.firstWeekday - 1 + offset) % 7
                                    let seconds = totals[weekday + 1] ?? 0
                                    HStack {
                                        Text(cal.weekdaySymbols[weekday]).frame(width: 84, alignment: .leading)
                                        ProgressView(value: seconds, total: max(1, totals.values.max() ?? 0)).tint(coral)
                                        Text(duration(seconds)).monospacedDigit().frame(width: 84, alignment: .trailing)
                                    }.font(.callout)
                                }
                            }
                        }.plannerCard()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(maxWidth: 1000).padding(.horizontal, 20).padding(.bottom, 12)
    }

    private var reportTabs: some View {
        PlannerTabs(label: "Report", choices: ["Overview", "Sessions", "Habits"], selection: $tab).fixedSize()
    }
    private var filters: some View {
        HStack(spacing: 8) {
                Picker("Range", selection: $days) {
                    ForEach([7, 30, 90], id: \.self) { Text("\($0)D").tag($0) }
                    Text("Custom").tag(0)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("List", selection: $folder) {
                    Text("All lists").tag(String?.none)
                    ForEach(planner.folderNames, id: \.self) { Text($0).tag(Optional($0)) }
                }.labelsHidden().frame(maxWidth: 160)
        }
    }

    private func dailyChart(sessions: [RecordedSession], start: Date, end: Date) -> some View {
        let buckets = Dictionary(grouping: sessions) { cal.startOfDay(for: $0.started) }
        let dates = buckets.keys.sorted()
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Daily activity").font(.headline)
                Spacer()
                Toggle("Focus", isOn: $showWork)
                Toggle("Breaks", isOn: $showBreaks)
                Toggle("Total", isOn: $showTotal)
            }.toggleStyle(.button).controlSize(.small)
            if dates.isEmpty { Text("No sessions recorded in this period.").foregroundStyle(muted) }
            else {
                Chart(dates, id: \.self) { day in
                    let entries = buckets[day] ?? []
                    let work = entries.filter { $0.phase == .focus }.reduce(0) { $0 + $1.seconds } / 60
                    let rest = entries.filter { $0.phase != .focus }.reduce(0) { $0 + $1.seconds } / 60
                    if showWork {
                        BarMark(x: .value("Day", day, unit: .day), y: .value("Focus minutes", work))
                            .foregroundStyle(coral)
                    }
                    if showBreaks {
                        BarMark(x: .value("Day", day, unit: .day), y: .value("Break minutes", rest))
                            .foregroundStyle(Color.purple)
                    }
                    if showTotal {
                        LineMark(x: .value("Day", day, unit: .day), y: .value("Total minutes", work + rest))
                            .foregroundStyle(ink).symbol(.circle)
                    }
                }.chartXScale(domain: start...end).chartYAxisLabel("Minutes").frame(height: 155)
            }
        }.plannerCard()
    }

    private func activityCalendar(first: Date, last: Date, totals: [Date: TimeInterval]) -> some View {
        let aligned = cal.dateInterval(of: .weekOfYear, for: first)?.start ?? first
        let count = max(0, cal.dateComponents([.day], from: aligned, to: last).day ?? 0) + 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Activity calendar").font(.headline)
                Spacer()
                Text(first.formatted(.dateTime.month().day()) + " – " + last.formatted(.dateTime.month().day())).font(.caption).foregroundStyle(muted)
            }
            ScrollView(.horizontal) { LazyHGrid(rows: Array(repeating: GridItem(.fixed(12), spacing: 3), count: 7), spacing: 3) {
                ForEach(0..<count, id: \.self) { offset in
                    let day = cal.date(byAdding: .day, value: offset, to: aligned) ?? aligned
                    let seconds = totals[day] ?? 0
                    let label = day.formatted(date: .abbreviated, time: .omitted) + ", " + duration(seconds)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(day < first ? Color.clear : seconds == 0 ? ink.opacity(0.10) : coral.opacity(min(1, 0.35 + seconds / 7200)))
                        .frame(width: 12, height: 12).help(label).accessibilityLabel(label).accessibilityHidden(day < first)
                }
            }.frame(height: 102) }.defaultScrollAnchor(.trailing)
        }.plannerCard()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(muted)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).plannerCard()
    }

    private func export(_ sessions: [RecordedSession]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "LifeOS sessions.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rows = sessions.map { [$0.title, $0.phase.rawValue, $0.started.ISO8601Format(), $0.ended.ISO8601Format(), String(Int($0.seconds))] }
        let csv = ([["Task", "Phase", "Started", "Ended", "Active seconds"]] + rows).map { row in
            row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }.joined(separator: "\r\n")
        do { try csv.write(to: url, atomically: true, encoding: .utf8) }
        catch { planner.message = error.localizedDescription }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }
}
