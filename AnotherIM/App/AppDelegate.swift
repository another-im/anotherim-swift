import PushKit
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = AppLogger()
    private var env: AppEnvironment?
    private var voIPPushRegistry: PKPushRegistry?

    func bind(env: AppEnvironment) {
        self.env = env
        guard voIPPushRegistry == nil, env.calls != nil else { return }

        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        voIPPushRegistry = registry
    }

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        logger.log(
            "[push]",
            .trace,
            "APNs token received",
            ["token": token.lowerHexString]
        )
        guard let env else { return }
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
}

extension AppDelegate: @preconcurrency PKPushRegistryDelegate {
    func pushRegistry(_: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP, let env else { return }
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
        guard type == .voIP, let env else { return }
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
        guard let env else {
            logger.log("[push]", .error, "VoIP push ignored: environment unavailable")
            return
        }
        logger.log(
            "[push]",
            .trace,
            "VoIP push received",
            ["payload": String(describing: payload.dictionaryPayload)]
        )
        await env.handleIncomingVoIPPush(
            payload.dictionaryPayload["fpushEncrypted"] as? String
        )
    }
}
