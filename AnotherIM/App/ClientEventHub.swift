import another_xmpp
import Foundation

actor ClientEventHub {
    private var continuations: [UUID: AsyncStream<ClientEvent>.Continuation] = [:]

    func events() -> AsyncStream<ClientEvent> {
        let subscriptionIdentifier = UUID()

        return AsyncStream { continuation in
            Task {
                self.addContinuation(
                    continuation,
                    subscriptionIdentifier: subscriptionIdentifier
                )
            }

            continuation.onTermination = { _ in
                Task {
                    await self.removeContinuation(subscriptionIdentifier: subscriptionIdentifier)
                }
            }
        }
    }

    func yield(_ event: ClientEvent) {
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }

    func finish() {
        for continuation in continuations.values {
            continuation.finish()
        }
        continuations.removeAll()
    }

    private func addContinuation(
        _ continuation: AsyncStream<ClientEvent>.Continuation,
        subscriptionIdentifier: UUID
    ) {
        continuations[subscriptionIdentifier] = continuation
    }

    private func removeContinuation(subscriptionIdentifier: UUID) {
        continuations[subscriptionIdentifier] = nil
    }
}
