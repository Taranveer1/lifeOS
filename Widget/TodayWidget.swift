import SwiftUI
import WidgetKit

struct WidgetRow: Codable, Identifiable {
    var id: UUID
    var title: String
    var kind: String
    var date: Date?
}
struct DayEntry: TimelineEntry {
    var date: Date
    var rows: [WidgetRow]
}
struct DayProvider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry {
        DayEntry(date:.now,rows:[WidgetRow(id:UUID(),title:"Plan your morning",kind:"task")])
    }
    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) { completion(context.isPreview ? placeholder(in:context) : read()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        completion(Timeline(entries:[read()],policy:.after(.now.addingTimeInterval(900))))
    }
    private func read() -> DayEntry {
        guard let group = Bundle.main.object(forInfoDictionaryKey:"LifeOSWidgetGroup") as? String,
              let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:group)?.appendingPathComponent("today.json"),
              let data = try? Data(contentsOf:url), let rows = try? JSONDecoder().decode([WidgetRow].self,from:data) else {
            return DayEntry(date:.now,rows:[])
        }
        return DayEntry(date:.now,rows:rows.filter { $0.date.map(Calendar.current.isDateInToday) ?? false })
    }
}
@main struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"LifeOSToday",provider:DayProvider()) { entry in
            VStack(alignment:.leading,spacing:6) {
                Label("Today",systemImage:"sun.max.fill").bold().foregroundStyle(.orange)
                if entry.rows.isEmpty { Text("Nothing scheduled").font(.caption).foregroundStyle(.secondary) }
                ForEach(entry.rows.prefix(4)) { item in
                    Link(destination:URL(string:"lifeos://item/\(item.id)")!) {
                        Label(item.title,systemImage:item.kind == "event" ? "calendar" : "square").font(.caption).lineLimit(1)
                    }
                }
                Spacer(minLength:0)
            }.frame(maxWidth:.infinity,alignment:.leading).containerBackground(.background,for:.widget)
        }.configurationDisplayName("LifeOS Today").description("Your tasks and events for today.").supportedFamilies([.systemSmall,.systemMedium])
    }
}
