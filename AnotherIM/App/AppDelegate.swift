import PushKit
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate, PKPushRegistryDelegate {
    @MainActor private weak var env: AppEnvironment?
    @MainActor private var pendingWakeRecovery = false
    private var pushRegistry: PKPushRegistry?

    @MainActor
    func bind(env: AppEnvironment) {
        self.env = env
        guard pendingWakeRecovery else { return }
        pendingWakeRecovery = false
        Task {
            await env.recoverCallsAfterPushWake()
        }
    }

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        pushRegistry = registry
        return true
    }

    func pushRegistry(_: PKPushRegistry, didUpdate _: PKPushCredentials, for _: PKPushType) {}

    func pushRegistry(_: PKPushRegistry, didInvalidatePushTokenFor _: PKPushType) {}

    func pushRegistry(_: PKPushRegistry, didReceiveIncomingPushWith _: PKPushPayload, for _: PKPushType, completion: @escaping () -> Void) {
        Task { @MainActor in
            if let env {
                await env.recoverCallsAfterPushWake()
            } else {
                pendingWakeRecovery = true
            }
            completion()
        }
    }
}
