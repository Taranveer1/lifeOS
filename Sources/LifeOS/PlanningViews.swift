import SwiftUI

struct FindTimeView: View {
    @EnvironmentObject private var planner: Planner
    @Environment(\.dismiss) private var dismiss
    let request: ScheduleRequest
    @State private var day: Date
    @State private var minutes = 45
    @State private var allHours = false
    @State private var afterDue = false
    @State private var reserving = false
    @State private var issue: String?
    @State private var settingsOpen = false

    init(request: ScheduleRequest) {
        self.request = request
        _day = State(initialValue: request.suggestedStart ?? .now)
        _minutes = State(initialValue: request.duration ?? 45)
        _issue = State(initialValue: request.issue)
    }

    private var task: Item? { planner.active.first { $0.id == request.taskID } }
    private var block: Item? { request.blockID.flatMap { id in planner.active.first { $0.id == id } } ?? planner.upcomingBlock(for:request.taskID) }
    private var deadline: Date? { task.flatMap { FreeTime.deadline(for:$0, calendar:.current) } }
    private func slots(_ day: Date) -> [DateInterval] {
        let candidates = FreeTime.slots(on:day, minutes:minutes, now:.now, deadline:afterDue ? nil : deadline,
                                        events:planner.active, excluding:block?.id)
        return candidates.filter {
            allHours || (Calendar.current.component(.hour, from:$0.start) >= 8
                         && $0.end <= Calendar.current.date(bySettingHour:20, minute:0, second:0, of:day)!)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlannerSheetHeader(title: "Find time", icon: "calendar.badge.clock", subtitle: task?.title, escapeCloses: true)
            if let task {
                let calendarID = block?.apple?.calendarID ?? planner.destination(for: .event)
                let options = slots(day)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            VStack(alignment: .leading, spacing: 11) {
                                if let due = task.date {
                                    LabeledContent("Reminder due", value: due.formatted(date: .abbreviated, time: task.allDay ? .omitted : .shortened))
                                }
                                if let start = block?.date {
                                    LabeledContent("Current work block", value: start.formatted(date: .abbreviated, time: .shortened))
                                }
                                LabeledContent("Calendar", value: planner.sources[.calendar]?.first { $0.id == calendarID }?.title ?? (planner.demo ? "Demo workspace" : "Choose in Connections & settings"))
                                if !planner.canBook(into: calendarID) {
                                    Button("Choose a writable calendar…") {
                                        planner.settingsTab = "Apple & iCloud"
                                        settingsOpen = true
                                    }
                                }
                                Divider()
                                DatePicker("Day", selection: $day, displayedComponents: .date)
                                VStack(alignment: .leading, spacing: 7) {
                                    Text("Duration").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Picker("Duration", selection: $minutes) {
                                        ForEach(Array(Set([15, 30, 45, 60, 90, 120, request.duration ?? 45])).sorted(), id: \.self) { Text("\($0) min").tag($0) }
                                    }.pickerStyle(.segmented).labelsHidden()
                                }
                                Toggle("Show all hours", isOn: $allHours)
                                if deadline != nil { Toggle("Include time after the deadline", isOn: $afterDue) }
                            }.toggleStyle(.switch).controlSize(.small).plannerCard()

                            if options.isEmpty {
                                HStack(alignment: .top, spacing: 11) {
                                    Image(systemName: "calendar.badge.clock").font(.title3).foregroundStyle(muted)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("No openings for this duration").font(.headline)
                                        Text("Try another day, a shorter block, or a wider time range.")
                                            .font(.callout).foregroundStyle(muted)
                                    }
                                }.plannerCard()
                            } else {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(block == nil ? "Choose a time to book" : "Choose a time to move this block")
                                        .font(.headline).accessibilityAddTraits(.isHeader)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 8) {
                                        ForEach(options, id: \.start) { slot in
                                            Button {
                                                reserving = true
                                                issue = nil
                                                Task {
                                                    defer { reserving = false }
                                                    do { try await planner.book(request, slot: slot, allowAfterDue: afterDue); dismiss() }
                                                    catch { issue = error.localizedDescription }
                                                }
                                            } label: {
                                                Text(slot.start.formatted(date: .omitted, time: .shortened))
                                                    .monospacedDigit().frame(maxWidth: .infinity)
                                            }.buttonStyle(PlannerActionStyle())
                                                .disabled(reserving || !planner.canBook(into: calendarID))
                                                .accessibilityIdentifier(slot.start == options.first?.start ? "find-time-first-slot" : "find-time-slot")
                                                .id(slot.start)
                                                .help(block == nil ? "Reserve this time in Calendar" : "Move the existing work block here")
                                        }
                                    }
                                }.plannerCard()
                            }
                        }.padding(16)
                    }.onChange(of: options, initial: true) {
                        if planner.canBook(into: calendarID), let start = request.suggestedStart, let near = options.first(where: { $0.start >= start }) {
                            scroll.scrollTo(near.start, anchor: .center)
                        }
                    }
                }
                if reserving || issue != nil {
                    Divider()
                    HStack {
                        if reserving { ProgressView("Checking availability…").controlSize(.small) }
                        if let issue { Text(issue).foregroundStyle(.red) }
                    }.padding(12)
                }
            } else {
                ContentUnavailableView("Task unavailable", systemImage: "checklist")
            }
        }.background(soft.opacity(0.6)).plannerSheetSize(width: 500, height: 550).modifier(PlannerSurface())
        .sheet(isPresented: $settingsOpen, onDismiss: { planner.refresh(focus: day) }) { ConnectionsView() }
        .task {
            planner.refresh(focus:day)
            await planner.finishRefresh()
            if let preferred = request.suggestedStart {
                allHours = !(8..<20).contains(Calendar.current.component(.hour, from:preferred))
            } else if slots(day).isEmpty {
                for offset in 1...14 {
                    let next = Calendar.current.date(byAdding:.day, value:offset, to:day)!
                    if !slots(next).isEmpty { day = next; break }
                }
            }
        }.onChange(of:day) { _,focus in planner.refresh(focus:focus) }
    }
}

struct DailyReviewView: View {
    @EnvironmentObject private var planner: Planner
    @State private var scheduling: ScheduleRequest?
    @State private var issue: String?
    let day: Date
    var body: some View {
        let tasks = planner.reviewItems(on:day)
        VStack(alignment: .leading, spacing: 0) {
            PlannerSheetHeader(title: "Daily review", icon: "sun.horizon", subtitle: day.formatted(date: .complete, time: .omitted), escapeCloses: true)
            if tasks.isEmpty {
                ContentUnavailableView("Review complete", systemImage: "checkmark.circle",
                    description: Text("You’ve worked through this day’s unfinished tasks."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(tasks) { task in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(task.title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                                if let due = task.date {
                                    Label("Due " + due.formatted(date: .abbreviated, time: task.allDay ? .omitted : .shortened), systemImage: "calendar")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                HStack(spacing: 6) {
                                    Button("Done") {
                                        var done = task; done.completed = true
                                        if !planner.save(done, original: task, destination: task.apple?.calendarID) { issue = planner.message }
                                    }.disabled(task.readOnly)
                                    Button("Find another time") { scheduling = ScheduleRequest(taskID: task.id, reviewDate: day) }
                                    Button("Leave in Inbox") {
                                        do { try planner.markInbox(task.id, included: true, reviewedOn: day) }
                                        catch { issue = error.localizedDescription }
                                    }.accessibilityIdentifier("review-inbox-" + task.id.uuidString)
                                }.buttonStyle(PlannerActionStyle())
                            }.plannerCard()
                        }
                    }.padding(16)
                }
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red).padding(12) }
        }.background(soft.opacity(0.6)).plannerSheetSize(width: 500, height: 470).modifier(PlannerSurface())
        .sheet(item:$scheduling) { FindTimeView(request:$0) }
    }
}

struct NoteComparison: View {
    @EnvironmentObject private var planner: Planner
    let recovered: RecoveredNote
    var body: some View {
        let current = planner.items.first { $0.id == recovered.item.id } ?? planner.storedRecord(id: recovered.item.id)
        VStack(alignment: .leading, spacing: 0) {
            PlannerSheetHeader(title: "Compare note versions", icon: "rectangle.split.2x1", escapeCloses: true)
            HStack(alignment:.top,spacing:16) {
                version("Current", item:current)
                version("Recovered edit", item:recovered.item)
            }.padding(16)
        }.background(soft.opacity(0.6)).plannerSheetSize(width: 660, height: 430).modifier(PlannerSurface())
    }
    private func version(_ title:String, item:Item?) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(.headline)
            if let item {
                Text(item.title).font(.title3.bold())
                Text(item.deleted ? "In Trash" : "Revision \(item.revision)").font(.caption).foregroundStyle(.secondary)
                ScrollView { Text(item.body).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                if !item.folder.isEmpty { Label(item.folder,systemImage:"folder") }
                if !item.tags.isEmpty { Text(item.tags.joined(separator:" · ")) }
                ForEach(item.attachments) { Label($0.name,systemImage:"paperclip") }
            } else { Text("This version is unavailable in the current workspace.") }
            Spacer(minLength:0)
        }.plannerCard()
    }
}
