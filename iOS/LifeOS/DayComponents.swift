import SwiftUI

struct WeekEnergy: View {
    let entries: [Entry]
    let ending: Date

    var body: some View {
        let cal = Calendar.current
        let days = (-6...0).compactMap { cal.date(byAdding: .day, value: $0, to: ending) }
        let totals = days.map { day -> Double? in
            let known = entries.filter { cal.isDate($0.date, inSameDayAs: day) && !$0.unknownEnergy }
            return known.isEmpty ? nil : known.reduce(0) { $0 + $1.energy }
        }
        let maximum = max(totals.compactMap { $0 }.max() ?? 0, 1)
        VStack(alignment: .trailing, spacing: 5) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(days.indices, id: \.self) { index in
                    let total = totals[index]
                    let color = index == days.indices.last ? Ink.signal : Ink.muted
                    RoundedRectangle(cornerRadius: 2)
                        .fill(total == nil ? Ink.line : color)
                        .frame(height: max(2, 36 * (total ?? 0) / maximum))
                }
            }.frame(height: 36, alignment: .bottom)
            Text("Last 7 days").font(.caption2).foregroundStyle(Ink.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Known calories logged over the last seven days")
        .accessibilityValue(zip(days, totals).map { day, total in
            day.formatted(.dateTime.weekday(.abbreviated)) + ", " + (total.map { $0.whole + " calories" } ?? "no known calories logged")
        }.joined(separator: ". "))
    }
}

struct MacroStrip: View {
    var entries: [Entry]
    var goals: MacroGoals? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            macro("Protein", \.protein, goal: goals?.protein)
            macro("Carbs", \.carbs, goal: goals?.carbs)
            macro("Fat", \.fat, goal: goals?.fat)
        }
    }

    private func macro(_ title: String, _ path: KeyPath<Food, Double?>, goal: Int?) -> some View {
        let values = entries.compactMap { $0.nutrient(path) }
        let total = values.reduce(0, +)
        let known = !values.isEmpty || entries.isEmpty
        let amount = known ? "\(total.amount) g" : "Unknown"
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Ink.muted)
            Text(amount).font(.subheadline.weight(.semibold).monospacedDigit())
            if let goal {
                Text("of \(goal.formatted()) g").font(.caption).foregroundStyle(Ink.muted)
                if known {
                    ProgressView(value: min(total / Double(max(1, goal)), 1)).tint(Ink.signal)
                        .accessibilityHidden(true)
                }
            }
            if !values.isEmpty && values.count < entries.count {
                Text("Partial").font(.caption2).foregroundStyle(Ink.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct BudgetSummary: View {
  var now: Date
  #if PERSONAL_TEST_BUILD
    @EnvironmentObject var breaks: PersonalBreakStore
    var remaining: String { "\(max(0,breaks.budget-breaks.allocated(now))) min left" }
    var end: Date? { breaks.end(at: now) }
    var cooldown: Date? { end?.addingTimeInterval(300) }
  #else
    @EnvironmentObject var screen: ScreenTimeStore
    var remaining: String {
      screen.policy.map { "\(max(0,$0.limit-$0.used)) min left" } ?? "Set up"
    }
    var end: Date? { screen.policy?.window?.ends }
    var cooldown: Date? { screen.policy?.cooldown }
  #endif
  var body: some View {
    HStack {
      Label("Screen budget", systemImage: "hourglass")
      Spacer()
      VStack(alignment: .trailing) {
        Text(remaining).fontWeight(.semibold)
        if let end, end > now {
          Text("Break until \(end.formatted(date:.omitted,time:.shortened))").font(.caption)
        } else if let cooldown, cooldown > now {
          Text("Cooldown until \(cooldown.formatted(date:.omitted,time:.shortened))").font(.caption)
        }
      }
      Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
        .accessibilityHidden(true)
    }.font(.subheadline).panel()
  }
}
struct NotificationDestination: View {
  @State private var section = "Calendar"
  let route: String
  @EnvironmentObject var journal: Journal
  @EnvironmentObject var board: PhoneTasks
  @Environment(\.dismiss) var dismiss
  var body: some View {
    let parts = route.split(separator: ":").map(String.init)
    let value = parts.dropFirst().first ?? ""
    let day = Date(timeIntervalSince1970: Double(value) ?? Date.now.timeIntervalSince1970)
    switch parts.first {
    case "pantry": PantryView(edit: (journal.data.pantry ?? []).first { $0.id.uuidString == value })
    case "block":
      if let block = journal.sessions.first(where: { $0.id.uuidString == value }) {
        BlockDetail(block: block)
      } else {
        unavailable
      }
    case "food": FoodSheet(date: day, initialMeal: parts.last.flatMap(Meal.init(rawValue:)))
    case "task":
      if let task = board.tasks.first(where: { $0.id.lastPathComponent == value }) {
        NavigationStack {
          MobileTaskRow(task: task).padding().navigationTitle("Task reminder").toolbar {
            Button("Done") { dismiss() }
          }
        }
      } else {
        unavailable
      }
    default:
      NavigationStack {
        PlanHub(section: $section, day: day).toolbar { Button("Done") { dismiss() } }
      }
    }
  }
  var unavailable: some View {
    VStack {
      Text("This item is no longer available.")
      Button("Done") { dismiss() }
    }
  }
}
