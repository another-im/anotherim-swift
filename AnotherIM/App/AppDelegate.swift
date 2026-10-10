import PushKit
import UIKit
import UserNotifications

/// The system's push callbacks: the APNs token (both platforms), the
/// PushKit token and its calls (iOS only: the Mac has no PushKit and no
/// CallKit, so a call comes as an alert push the extension shows as a notice
/// with Answer and Decline), background wakes, and what the person does with
/// a notice.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let env = AppEnvironment.makeDefault()

    private let logger = AppLogger()
    private var voIPPushRegistry: PKPushRegistry?

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Before launching ends, so a notice action that launched the app reaches it.
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(AppPushNotice.categories())
        if AppPushConfiguration.Platform.current.usesVoIPPush {
            configureVoIPPushRegistry()
        } else {
            logger.log("[push]", .trace, "no PushKit on this platform: calls come through APNs")
        }
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        logger.log(
            "[push]",
            .trace,
            "APNs token received",
            ["token": token.lowerHexString]
        )
        Task {
            await env.registerPushToken(token)
        }
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        logger.log(
            "[push]",
            .error,
            "APNs registration failed",
            ["error": error.localizedDescription]
        )
    }

    /// A background push: mod_apush's wake (apushd sends it
    /// `content-available` with no alert).
    func application(_: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await env.handleBackgroundPush(userInfo)
    }

    private func configureVoIPPushRegistry() {
        guard voIPPushRegistry == nil else { return }

        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        voIPPushRegistry = registry
        logger.log("[push]", .trace, "PushKit registry configured")
    }
}

extension AppDelegate: @preconcurrency PKPushRegistryDelegate {
    func pushRegistry(_: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        logger.log(
            "[push]",
            .trace,
            "VoIP token received",
            ["token": pushCredentials.token.lowerHexString]
        )
        Task {
            await env.registerVoIPPushToken(pushCredentials.token)
        }
    }

    func pushRegistry(_: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        logger.log("[push]", .warn, "VoIP token invalidated")
        Task {
            await env.invalidateVoIPPushToken()
        }
    }

    func pushRegistry(
        _: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType
    ) async {
        guard type == .voIP else { return }
        #if DEBUG
            AppPushDiagnosticsStore.recordVoIPPushReceived()
        #endif
        logger.log(
            "[push]",
            .trace,
            "VoIP push received",
            ["payload": String(describing: payload.dictionaryPayload)]
        )
        await env.handleIncomingVoIPPush(
            payload.dictionaryPayload["apushEncrypted"] as? String
        )
    }
}

extension AppDelegate: @preconcurrency UNUserNotificationCenterDelegate {
    /// With the app on screen its own views show what came, a call
    /// included (it rings in the app once its propose arrives).
    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        []
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        logger.log("[push]", .trace, "notice response", ["action": response.actionIdentifier])
        await env.handleNoticeResponse(
            actionIdentifier: response.actionIdentifier,
            content: response.notification.request.content
        )
    }
}
