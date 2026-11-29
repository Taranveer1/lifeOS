import SwiftUI

struct TodaySuggestionCard: View {
    @EnvironmentObject private var planner: Planner
    let item: Item

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                details.frame(minWidth: 130, maxWidth: .infinity, alignment: .leading)
                planButton
            }
            VStack(alignment: .leading, spacing: 12) { details; planButton }
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(soft, in: RoundedRectangle(cornerRadius: 12))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Calendar.current.isDateInToday(item.created) ? "Recently added" : "Next task")
                .font(.caption.weight(.medium)).foregroundStyle(muted)
            Text(item.title).font(.headline).foregroundStyle(ink).lineLimit(2)
            Label {
                if let due = item.date {
                    Text("Due " + due.formatted(date: .abbreviated, time: item.allDay ? .omitted : .shortened))
                } else { Text("No due date") }
            } icon: { Image(systemName: "calendar") }
                .font(.caption).foregroundStyle(muted)
        }
    }

    private var planButton: some View {
        Button { planner.planForToday(item) } label: {
            Label("Plan for today", systemImage: "sun.max").font(.callout.weight(.semibold))
                .foregroundStyle(ink).padding(.horizontal, 10).padding(.vertical, 7)
                .background(paper, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize().accessibilityIdentifier("today-plan-suggestion")
    }
}
