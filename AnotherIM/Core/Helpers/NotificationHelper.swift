import UserNotifications

enum NotificationHelper {
    enum NotificationError: Error {
        case authError
    }

    static func requestAuthorization(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .badge, .sound]
        ) { granted, error in
            if let error {
                print("NotificationHelper error: \(error.localizedDescription)")
            }
            print("Notifications allowed: \(granted)")
            completion(granted)
        }
    }

    static func makeNotification(
        name: String,
        body: String
    ) {
        // TODO: - here we will create notification
        // let content = makeContent(for: UserData.Preferences.Notifications.notificationPreview, name: name, body: body)
    }

    private static func makeContent(
        for mode: NotificationPreview,
        name: String,
        body: String
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()

        switch mode {
        case .nameAndMessage:
            content.title = name
            content.body = body

        case .onlyName:
            content.title = name
            content.body = L10n.Preferences.Notifications.DisplayMode.new

        case .hidden:
            content.title = L10n.Preferences.Notifications.DisplayMode.new
            content.body = ""
        }

        return content
    }
}
