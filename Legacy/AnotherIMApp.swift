import Combine
import Observation
import SwiftUI
import UserNotifications

let appStore = makeStore()

import OSLog

private let pushLogger = Logger(
    subsystem: "im.narayana.anotherim.ios",
    category: "push"
)

@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("AppAppearance") var appAppearance: AppAppearance = .system
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        // There's a bug on iOS 17 where sheet may not load with large title, even if modifiers are set, which causes some tests to fail
        // https://stackoverflow.com/questions/77253122/swiftui-navigationstack-title-loads-inline-instead-of-large-when-sheet-is-pres
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(Color.Material.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        Task {
                            await appStore.send(.accounts(.reconnectAll))
                            await appStore.send(.push(.syncRegistrations))
                        }

                    case .inactive:
                        break

                    case .background:
                        Task {
                            await appStore.send(.accounts(.disconnectAll))
                        }

                    @unknown default:
                        break
                    }
                }
                .preferredColorScheme(appAppearance.colorScheme)
        }
    }
}

/// Adapter
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let notificationDelegate = AppNotificationDelegate()

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        Task {
            await appStore.send(.push(.bootstrap))
        }
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let tokenHex = Self.hexToken(deviceToken)
        Task {
            await appStore.send(.push(.apnsTokenReceived(tokenHex)))
        }
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let reason = error.localizedDescription
        Task {
            await appStore.send(.push(.apnsRegistrationFailed(reason)))
        }
    }

    func application(_: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        let payload = RemotePushPayloadParser.parse(userInfo)
        Task {
            await appStore.send(.push(.remoteNotificationReceived(payload)))
        }
        completionHandler(.newData)
    }

    fileprivate static func hexToken(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }
}

final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let payload = RemotePushPayloadParser.parse(userInfo)

        #if DEBUG
            let keys = userInfo.keys.map { "\($0)" }.sorted().joined(separator: ", ")
            let visiblePayload = userInfo
                .map { "\($0.key)=\($0.value)" }
                .sorted()
                .joined(separator: " | ")

            pushLogger.info("push.tap.keys: \(keys, privacy: .public)")
            pushLogger.info("push.tap.userInfo: \(visiblePayload, privacy: .public)")
            pushLogger.info("push.tap.payload: \(String(describing: payload), privacy: .public)")
        #endif

        Task {
            await appStore.send(.push(.notificationTapped(payload)))
        }
        completionHandler()
    }

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // completionHandler([.banner, .sound, .badge])
        completionHandler([])
    }
}

private enum RemotePushPayloadParser {
    static func parse(_ userInfo: [AnyHashable: Any]) -> RemotePushPayload {
        RemotePushPayload(
            accountJid: userInfo["accountJid"] as? String,
            dialogId: userInfo["dialogId"] as? String,
            messageId: userInfo["messageId"] as? String,
            rawType: userInfo["type"] as? String
        )
    }
}
