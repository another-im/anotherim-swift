import PushKit
import UIKit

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

    /// A background push. The only one acted on is a read push (apushd sends
    /// it as a silent `background` push with the sealed summary): the chat
    /// was read or answered on another device, so its delivered notices are
    /// withdrawn. A wake has nothing to show and needs nothing here.
    func application(
        _: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard let envelope = userInfo["apushEncrypted"] as? String,
              case .read(let account, let chat) = try? AppPushEncryption.decryptPayload(envelope),
              let account = try? BareJID(account)
        else {
            if userInfo["apushKind"] as? String == "read" {
                logger.log("[push]", .warn, "read push whose envelope names no chat")
            }
            return .noData
        }
        logger.log("[push]", .trace, "read push", ["chat": AppPushThread.bareJID(chat)])
        await ChatNotificationWithdrawal.withdraw(account: account, chat: chat)
        return .newData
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
