import PushKit
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = AppLogger()
    private var env: AppEnvironment?
    private var environmentWaiters: [CheckedContinuation<AppEnvironment, Never>] = []
    private var voIPPushRegistry: PKPushRegistry?
    private var pendingVoIPTokenInvalidation = false

    func bind(env: AppEnvironment) {
        self.env = env

        let waiters = environmentWaiters
        environmentWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: env)
        }

        let token = voIPPushRegistry?.pushToken(for: .voIP)
        let invalidated = pendingVoIPTokenInvalidation
        pendingVoIPTokenInvalidation = false
        guard invalidated || token != nil else { return }

        Task {
            if invalidated {
                await env.invalidateVoIPPushToken()
            }
            if let token {
                await env.registerVoIPPushToken(token)
            }
        }
    }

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

    private func configureVoIPPushRegistry() {
        guard voIPPushRegistry == nil else { return }

        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        voIPPushRegistry = registry
        logger.log("[push]", .trace, "PushKit registry configured")
    }

    private func boundEnvironment() async -> AppEnvironment {
        if let env {
            return env
        }
        return await withCheckedContinuation { continuation in
            environmentWaiters.append(continuation)
        }
    }
}

extension AppDelegate: @preconcurrency PKPushRegistryDelegate {
    func pushRegistry(_: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        pendingVoIPTokenInvalidation = false
        logger.log(
            "[push]",
            .trace,
            "VoIP token received",
            ["token": pushCredentials.token.lowerHexString]
        )
        guard let env else { return }
        Task {
            await env.registerVoIPPushToken(pushCredentials.token)
        }
    }

    func pushRegistry(_: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        logger.log("[push]", .warn, "VoIP token invalidated")
        guard let env else {
            pendingVoIPTokenInvalidation = true
            return
        }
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
        let env = await boundEnvironment()
        await env.handleIncomingVoIPPush(
            payload.dictionaryPayload["fpushEncrypted"] as? String
        )
    }
}
