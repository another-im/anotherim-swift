import PushKit
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let env = AppEnvironment.makeDefault()

    private let logger = AppLogger()
    private var voIPPushRegistry: PKPushRegistry?

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        configureVoIPPushRegistry()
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
