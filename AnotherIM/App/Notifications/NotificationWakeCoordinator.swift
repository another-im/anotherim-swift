import another_xmpp
import Foundation

@MainActor
final class NotificationWakeCoordinator {
    private var task: Task<Void?, Never>?

    func handleWake(env: AppEnvironment) async {
        if let task {
            await task.value
            return
        }

        let task = Task { @MainActor [weak env] in
            await env?.runNotificationWakePipeline()
        }
        self.task = task
        await task.value
        self.task = nil
    }
}

@MainActor
extension AppEnvironment {
    func handlePushWake() async {
        await notificationWakeCoordinator.handleWake(env: self)
    }

    func runNotificationWakePipeline() async {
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
            await connectActiveClients()
            await syncPushRegistrations()
        } catch {}
    }

    private func connectActiveClients() async {
        for owner in await clients.activeOwners() {
            try? await clients.send(.init(owner: owner, action: .connect))
        }
    }
}
