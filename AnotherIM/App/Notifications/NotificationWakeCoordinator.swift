import another_xmpp
import Foundation

enum NotificationWakeResult {
    case skippedLocked
    case started
    case failed

    func merged(with result: NotificationWakeResult) -> NotificationWakeResult {
        switch (self, result) {
        case (.failed, _), (_, .failed):
            return .failed

        case (.started, _), (_, .started):
            return .started

        case (.skippedLocked, .skippedLocked):
            return .skippedLocked
        }
    }
}

@MainActor
final class NotificationWakeCoordinator {
    private let debounceNanoseconds: UInt64 = 1_000_000_000

    private var task: Task<NotificationWakeResult, Never>?
    private var receivedRevision = 0
    private var completedRevision = 0

    func handleWake(env: AppEnvironment) async -> NotificationWakeResult {
        receivedRevision += 1
        env.notifications.beginPushWakeWindow()

        if let task {
            return await task.value
        }

        let task = Task { [weak self, weak env] () -> NotificationWakeResult in
            guard let self else { return .failed }
            defer { self.task = nil }

            var mergedResult: NotificationWakeResult = .skippedLocked

            while completedRevision < receivedRevision {
                let targetRevision = receivedRevision
                try? await Task.sleep(nanoseconds: debounceNanoseconds)

                guard let env else {
                    return mergedResult.merged(with: .failed)
                }

                env.notifications.beginPushWakeWindow()
                let result = await env.runNotificationWakePipeline()
                mergedResult = mergedResult.merged(with: result)
                completedRevision = targetRevision
            }

            return mergedResult
        }

        self.task = task
        return await task.value
    }
}

@MainActor
extension AppEnvironment {
    func handlePushWake() async -> NotificationWakeResult {
        await notificationWakeCoordinator.handleWake(env: self)
    }

    func runNotificationWakePipeline() async -> NotificationWakeResult {
        guard let store else {
            return .skippedLocked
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
            return .started
        } catch {
            return .failed
        }
    }

    private func connectActiveClients() async {
        for owner in await clients.activeOwners() {
            try? await clients.send(.init(owner: owner, action: .connect))
        }
    }
}
