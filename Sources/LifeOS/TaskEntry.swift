import SwiftUI

extension Planner {
    func taskFromEntry(_ input: String, now: Date = .now) -> Item {
        let parsed = CaptureParser.parse(input, now: now)
        let day = parsed.date ?? now
        return Item(kind: .task, title: parsed.title, date: parsed.hasTime ? day : Calendar.current.startOfDay(for: day), allDay: !parsed.hasTime, tags: parsed.tags)
    }
}

struct TaskEntryBar: View {
    @EnvironmentObject private var planner: Planner
    @State private var text = ""
    @State private var detailDraftID: UUID?
    @State private var receiptID: UUID?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: "plus").foregroundStyle(coral)
                TextField("Add a task for today…", text: $text).textFieldStyle(.plain)
                    .focused($focused).onSubmit(add)
                    .accessibilityIdentifier("tasks-quick-title")
                    .help("You can include a date and time, such as tomorrow at 3 pm")
                Button {
                    let item = planner.taskFromEntry(text)
                    detailDraftID = item.id
                    planner.editor = Editor(item: item)
                } label: { Label("Schedule…", systemImage: "calendar") }
                    .buttonStyle(.plain).foregroundStyle(muted).fixedSize()
                    .accessibilityIdentifier("tasks-schedule")
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add", action: add).buttonStyle(.borderedProminent).controlSize(.small)
                }
            }.padding(.horizontal, 12).frame(height: 41)
                .background(soft, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focused ? coral.opacity(0.6) : .clear))
            if let receiptID, let item = planner.active.first(where: { $0.id == receiptID }) {
                let filteredOut = !planner.matches(item, planner.search)
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").foregroundStyle(coral)
                    Text(filteredOut ? "Task saved outside this filter." : "Added “" + item.title + "”")
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button(filteredOut ? "Clear filter" : "Open") {
                        if filteredOut { planner.search = ""; self.receiptID = nil }
                        else { planner.select(item.id) }
                    }.buttonStyle(.link)
                }.font(.caption).foregroundStyle(muted)
            }
        }.padding(.horizontal, 22).padding(.bottom, 9)
        .onChange(of: planner.lastCreatedTaskID) { _, id in
            if detailDraftID == id { text = ""; detailDraftID = nil }
            receiptID = id
        }
        .task(id: receiptID) {
            guard let id = receiptID, let item = planner.active.first(where: { $0.id == id }),
                  planner.matches(item, planner.search) else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { receiptID = nil }
        }
    }

    private func add() {
        let item = planner.taskFromEntry(text)
        guard !item.title.isEmpty else {
            if !text.isEmpty { planner.message = "Give the task a name." }
            return
        }
        if planner.save(item, original: nil, destination: planner.destination(for: .task)) {
            text = ""
            focused = true
        }
    }
}
