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

    func syncPushRegistration(for owner: BareJID) async {
        guard let tokenHex = UserDefaults.standard.string(forKey: AppNotificationConfig.tokenKey) else {
            return
        }

        await syncPushRegistration(tokenHex: tokenHex, for: owner)
    }

    private func syncPushRegistrations(tokenHex: String) async {
        let owners = await clients.onlineOwners()
        for owner in owners {
            await syncPushRegistration(tokenHex: tokenHex, for: owner)
        }
    }

    private func syncPushRegistration(tokenHex: String, for owner: BareJID) async {
        guard let registration = AppNotificationConfig.pushRegistration(tokenHex: tokenHex) else {
            return
        }

        try? await clients.sendIfOnline(.init(
            owner: owner,
            action: .push(.sync([registration]))
        ))
    }
}
