import another_xmpp_swift
import Observation
import UIKit

@MainActor
@Observable
final class ConversationScreenRowViewMessageModel {
    enum Phase {
        case idle
        case loading
        case ready(UIImage)
        case failed
    }

    var avatarPhase: Phase = .idle
    var attachmentPhase: Phase = .idle

    @ObservationIgnored private var anchor: MessageAnchor?
    @ObservationIgnored private var avatarTask: Task<Void, Never>?
    @ObservationIgnored private var attachmentTask: Task<Void, Never>?

    func bind(_ anchor: MessageAnchor) {
        guard self.anchor != anchor else { return }

        self.anchor = anchor
        avatarTask?.cancel()
        attachmentTask?.cancel()
        avatarPhase = .idle
        attachmentPhase = .idle
    }

    func loadAvatar(using loader: @escaping () async throws -> UIImage?) {
        guard case .idle = avatarPhase else { return }

        avatarPhase = .loading
        avatarTask = Task {
            avatarPhase = await load(using: loader)
        }
    }

    func loadAttachment(using loader: @escaping () async throws -> UIImage?) {
        guard case .idle = attachmentPhase else { return }

        attachmentPhase = .loading
        attachmentTask = Task {
            attachmentPhase = await load(using: loader)
        }
    }

    private func load(using loader: @escaping () async throws -> UIImage?) async -> Phase {
        do {
            let image = try await loader()
            guard !Task.isCancelled else { return .idle }
            return image.map(Phase.ready) ?? .failed
        } catch {
            guard !Task.isCancelled else { return .idle }
            return .failed
        }
    }
}
