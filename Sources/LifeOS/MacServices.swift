import AppKit
import UserNotifications
import WidgetKit

enum MacServices {
    private struct Snapshot: Codable { let id: UUID; let title: String; let kind: String; let date: Date? }
    static func widget(_ items: [Item]) {
        guard let group = Bundle.main.object(forInfoDictionaryKey:"LifeOSWidgetGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:group) else { return }
        let rows = items.filter { !$0.deleted && !$0.isDone(on:.now) && $0.isOnAgenda(on:.now) }.map {
            Snapshot(id:$0.id,title:$0.title,kind:$0.kind.rawValue,date:Calendar.current.startOfDay(for:.now))
        }
        let file = container.appendingPathComponent("today.json")
        guard let data = try? JSONEncoder().encode(rows), data != (try? Data(contentsOf:file)) else { return }
        if (try? data.write(to:file,options:.atomic)) != nil { WidgetCenter.shared.reloadTimelines(ofKind:"LifeOSToday") }
    }
    static func schedule(_ item: Item) async throws {
        guard Bundle.main.bundleIdentifier == "app.lifeos.planner" else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers:[item.id.uuidString])
        guard item.apple == nil, !item.deleted, !item.completed, let minutes = item.notificationMinutes, let start = item.date else { return }
        let date = start.addingTimeInterval(-Double(minutes)*60)
        guard date > Date() || item.kind == .habit else { return }
        guard try await center.requestAuthorization(options:[.alert,.sound]) else { throw PlannerError.message("The item was saved. Allow LifeOS notifications in System Settings to receive its alert.") }
        let content = UNMutableNotificationContent(); content.title = item.title; content.sound = .default
        let repeating = item.kind == .habit
        var components: Set<Calendar.Component> = [.year,.month,.day,.hour,.minute]
        if repeating {
            components = [.hour,.minute]
            if item.repeatRule == .weekly { components.insert(.weekday) }
            if item.repeatRule == .monthly || item.repeatRule == .yearly { components.insert(.day) }
            if item.repeatRule == .yearly { components.insert(.month) }
        }
        let trigger = UNCalendarNotificationTrigger(dateMatching:Calendar.current.dateComponents(components,from:date),repeats:repeating)
        try await center.add(UNNotificationRequest(identifier:item.id.uuidString,content:content,trigger:trigger))
    }
}
