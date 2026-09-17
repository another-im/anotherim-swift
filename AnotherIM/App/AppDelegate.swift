import os
import PushKit
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = Logger(subsystem: "im.narayana.anotherim.ios", category: "Push")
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
        guard let env else { return }
        Task {
            await env.registerPushToken(token)
        }
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        logger.error("APNs registration failed: \(error.localizedDescription, privacy: .public)")
    }
}

extension AppDelegate: @preconcurrency PKPushRegistryDelegate {
    func pushRegistry(_: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP, let env else { return }
        Task {
            await env.registerVoIPPushToken(pushCredentials.token)
        }
    }

    func pushRegistry(_: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP, let env else { return }
        Task {
            await env.invalidateVoIPPushToken()
        }
    }

    func pushRegistry(
        _: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType
    ) async {
        guard type == .voIP, let env else { return }
        await env.handleIncomingVoIPPush(
            payload.dictionaryPayload["fpushEncrypted"] as? String
        )
    }
}
