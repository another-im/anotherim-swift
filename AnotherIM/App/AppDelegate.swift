import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let notificationDelegate = AppNotificationDelegate()

    func bind(env: AppEnvironment) {
        RemoteNotificationBridge.bind(env: env)
    }

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        RemoteNotificationBridge.register(token: token)
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError _: Error) {}

    func application(_: UIApplication, didReceiveRemoteNotification _: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        RemoteNotificationBridge.handleWake()
        completionHandler(.newData)
    }
}

private final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_: UNUserNotificationCenter, didReceive _: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            RemoteNotificationBridge.handleWake()
        }
        completionHandler()
    }

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }
}

@MainActor
private enum RemoteNotificationBridge {
    private weak static var env: AppEnvironment?
    private static var pendingToken: Data?
    private static var hasPendingWake = false

    static func bind(env: AppEnvironment) {
        self.env = env

        if let token = pendingToken {
            pendingToken = nil
            register(token: token)
        }

        guard hasPendingWake else {
            return
        }

        hasPendingWake = false
        handleWake()
    }

    static func register(token: Data) {
        guard let env else {
            pendingToken = token
            return
        }

        Task { @MainActor in
            await env.registerPushToken(token)
        }
    }

    static func handleWake() {
        guard let env else {
            hasPendingWake = true
            return
        }

        Task { @MainActor in
            await env.handlePushWake()
        }
    }
}
