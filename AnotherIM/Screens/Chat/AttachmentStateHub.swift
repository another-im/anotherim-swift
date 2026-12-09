import SwiftUI

/// One subscription to `AttachmentService`'s events for a whole chat
/// screen, handed to its bubbles by URL. Each bubble used to subscribe
/// for itself, so every progress tick of any transfer woke every bubble
/// with a file on screen to compare URLs; now only the bubbles of that
/// file hear it.
@MainActor
final class AttachmentStateHub {
    private let account: BareJID
    private let service: () -> AttachmentService?
    private var listeners: [String: [UUID: AsyncStream<AttachmentState>.Continuation]] = [:]
    /// the last state each file on screen was heard in, for the message menu
    private var known: [String: AttachmentState] = [:]
    private var task: Task<Void, Never>?

    init(account: BareJID, service: @escaping () -> AttachmentService?) {
        self.account = account
        self.service = service
    }

    deinit {
        task?.cancel()
    }

    /// The states of one file from now on, until the caller stops listening.
    func states(of url: String) -> AsyncStream<AttachmentState> {
        let (stream, continuation) = AsyncStream<AttachmentState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listeners[url, default: [:]][id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in self?.drop(id, url: url) }
        }
        startIfNeeded()
        return stream
    }

    /// A bubble read its file's state on its own.
    func note(_ state: AttachmentState, url: String) {
        known[url] = state
    }

    /// The last state a file on screen was in, nil for one never drawn.
    func state(of url: String) -> AttachmentState? {
        known[url]
    }

    /// How many bubbles listen, for the tests.
    var listenerCount: Int {
        listeners.values.reduce(0) { $0 + $1.count }
    }

    private func drop(_ id: UUID, url: String) {
        listeners[url]?[id] = nil
        if listeners[url]?.isEmpty == true {
            listeners[url] = nil
            known[url] = nil
        }
        if listeners.isEmpty {
            task?.cancel()
            task = nil
        }
    }

    private func startIfNeeded() {
        guard task == nil, let service = service() else { return }
        let account = account
        task = Task { [weak self] in
            let events = await service.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                guard !event.isUpload, event.account == account else { continue }
                self?.deliver(event.state, url: event.url)
            }
        }
    }

    private func deliver(_ state: AttachmentState, url: String) {
        if listeners[url] != nil { known[url] = state }
        guard let continuations = listeners[url] else { return }
        for continuation in continuations.values {
            continuation.yield(state)
        }
    }
}

extension EnvironmentValues {
    /// The chat screen's hub; outside a chat screen each bubble subscribes itself.
    @Entry var attachmentStates: AttachmentStateHub?
}
