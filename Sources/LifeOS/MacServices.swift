import AppKit
import UserNotifications

enum MacServices {
    static func retireAlerts(for items: [Item]) {
        let ids = items.filter { !$0.isPlannerItem && $0.notificationMinutes != nil }.map { $0.id.uuidString }
        guard !ids.isEmpty, Bundle.main.bundleIdentifier == "app.lifeos.planner" else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
    static func schedule(_ item: Item) async throws {
        guard Bundle.main.bundleIdentifier == "app.lifeos.planner" else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers:[item.id.uuidString])
        guard item.isPlannerItem, item.apple == nil, item.archivedAt == nil, !item.deleted, !item.completed, let minutes = item.notificationMinutes, let start = item.date else { return }
        let date = start.addingTimeInterval(-Double(minutes)*60)
        guard date > Date() else { return }
        guard try await center.requestAuthorization(options:[.alert,.sound]) else { throw PlannerError.message("The item was saved. Allow LifeOS notifications in System Settings to receive its alert.") }
        let content = UNMutableNotificationContent(); content.title = item.title; content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        try await center.add(UNNotificationRequest(identifier:item.id.uuidString,content:content,trigger:trigger))
    }
}
