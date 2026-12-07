import AppKit
import UserNotifications

/// Posts Gleam's notifications and routes their buttons back into the app.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// Called with (category, action, userInfo) when a notification or one of
    /// its buttons is clicked. Clicking the notification itself is the "open" action.
    var onAction: ((String, String, [String: String]) -> Void)?

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "leftovers",
                                   actions: [UNNotificationAction(identifier: "remove", title: "Move Leftovers to Trash")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "memory",
                                   actions: [UNNotificationAction(identifier: "open", title: "Show Memory")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "disk",
                                   actions: [UNNotificationAction(identifier: "open", title: "Clean Up")],
                                   intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(id: String, title: String, body: String, category: String, info: [String: String] = [:]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.threadIdentifier = category
        content.userInfo = info
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let category = content.categoryIdentifier
        let action = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? "open" : response.actionIdentifier
        var info: [String: String] = [:]
        for (k, v) in content.userInfo { if let k = k as? String, let v = v as? String { info[k] = v } }
        Task { @MainActor in Notifier.shared.onAction?(category, action, info) }
        completionHandler()
    }

    /// Show banners even while Gleam is the frontmost app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
