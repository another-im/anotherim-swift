import another_xmpp
import UIKit
import UserNotifications

@MainActor
extension AppEnvironment {
    func bootstrapPushNotifications() async {
        if let tokenHex = UserDefaults.standard.string(forKey: AppNotificationConfig.tokenKey) {
            await syncPushRegistrations(tokenHex: tokenHex)
        }

        _ = try? await UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]
        )
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registerPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        UserDefaults.standard.set(tokenHex, forKey: AppNotificationConfig.tokenKey)
        await syncPushRegistrations(tokenHex: tokenHex)
    }

    func syncPushRegistrations() async {
        guard let tokenHex = UserDefaults.standard.string(forKey: AppNotificationConfig.tokenKey) else {
            return
        }

        await syncPushRegistrations(tokenHex: tokenHex)
    }

    private func syncPushRegistrations(tokenHex: String) async {
        guard let registration = AppNotificationConfig.pushRegistration(tokenHex: tokenHex) else {
            return
        }

        let owners = await clients.activeOwners()
        for owner in owners {
            try? await clients.send(.init(
                owner: owner,
                action: .push(.sync([registration]))
            ))
        }
    }
}
