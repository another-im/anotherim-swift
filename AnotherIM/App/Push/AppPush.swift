import another_xmpp
import UIKit
import UserNotifications

// MARK: - Push config
enum AppPushConfig {
    static let serviceJidRawValue = "push.another.im"

    static var module: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }

    static let tokenKey = "push.regularApnsTokenHex"
}

// MARK: - Push pipeline
@MainActor
extension AppEnvironment {
    func bootstrapPushNotifications() async {
        if let tokenHex = UserDefaults.standard.string(forKey: AppPushConfig.tokenKey) {
            await syncPushRegistrations(tokenHex: tokenHex)
        }

        _ = try? await UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]
        )
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registerPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        UserDefaults.standard.set(tokenHex, forKey: AppPushConfig.tokenKey)
        await syncPushRegistrations(tokenHex: tokenHex)
    }

    func handlePushWake() async {
        if let pushWakeTask {
            await pushWakeTask.value
            return
        }

        let task = Task { @MainActor in
            await runPushWakePipeline()
        }
        pushWakeTask = task
        await task.value
        pushWakeTask = nil
    }

    private func runPushWakePipeline() async {
        guard let store else {
            return
        }

        do {
            try await clients.startEnabledClients(
                from: store,
                ctx: clientsContext(),
                connect: false
            )
            await recoverCallsAfterPushWake(ttlSeconds: 60)

            for owner in await clients.activeOwners() {
                try? await clients.send(.init(owner: owner, action: .connect))
            }

            await syncPushRegistrations()
        } catch {}
    }

    func syncPushRegistrations() async {
        guard let tokenHex = UserDefaults.standard.string(forKey: AppPushConfig.tokenKey) else {
            return
        }

        await syncPushRegistrations(tokenHex: tokenHex)
    }

    private func syncPushRegistrations(tokenHex: String) async {
        guard !tokenHex.isEmpty else {
            return
        }

        guard
            let serviceJid = try? BareJID(AppPushConfig.serviceJidRawValue),
            let registration = try? PushRegistration(
                serviceJid: serviceJid,
                node: tokenHex,
                publishOptions: ["pushModule": [AppPushConfig.module]]
            )
        else {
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
