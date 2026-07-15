import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // TODO: Restore remote notification registration after XEP-0357 lands in another-xmpp-c.
        UNUserNotificationCenter.current().delegate = nil
        return true
    }
}

#if false
    // TODO: Restore after pure-C XEP-0357 integration.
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
            Task { @MainActor in
                let result = await RemoteNotificationBridge.handleWake()
                completionHandler(result.backgroundFetchResult)
            }
        }
    }

    private final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(_: UNUserNotificationCenter, didReceive _: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
            Task { @MainActor in
                _ = await RemoteNotificationBridge.handleWake()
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
            Task { @MainActor in
                _ = await handleWake()
            }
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

        static func handleWake() async -> NotificationWakeResult {
            guard let env else {
                hasPendingWake = true
                return .skippedLocked
            }

            return await env.handlePushWake()
        }
    }

    private extension NotificationWakeResult {
        var backgroundFetchResult: UIBackgroundFetchResult {
            switch self {
            case .skippedLocked:
                return .noData

            case .started:
                return .newData

            case .failed:
                return .failed
            }
        }
    }
#endif
