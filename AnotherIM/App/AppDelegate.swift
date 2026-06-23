import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let notificationDelegate = AppNotificationDelegate()

    func bind(env: AppEnvironment) {
        PushWakeRecovery.bind(env: env)
    }

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken _: Data) {}

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError _: Error) {}

    func application(_: UIApplication, didReceiveRemoteNotification _: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        PushWakeRecovery.recover()
        completionHandler(.newData)
    }
}

private final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_: UNUserNotificationCenter, didReceive _: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            PushWakeRecovery.recover()
        }
        completionHandler()
    }

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }
}

@MainActor
private enum PushWakeRecovery {
    private weak static var env: AppEnvironment?
    private static var hasPendingRecovery = false

    static func bind(env: AppEnvironment) {
        self.env = env

        guard hasPendingRecovery else {
            return
        }

        hasPendingRecovery = false
        recover()
    }

    static func recover() {
        guard let env else {
            hasPendingRecovery = true
            return
        }

        Task { @MainActor in
            await env.recoverCallsAfterPushWake()
        }
    }
}
