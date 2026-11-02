import AnotherComponents
import Combine
import Observation
import SwiftUI

extension AvatarPictures {
    /// The avatar layer's pictures for every new screen. `AvatarService` is
    /// an `ObservableObject`, which a view reading it through a closure does
    /// not follow; each of its changes moves `AvatarRevision`, which the closure
    /// reads, so the views it drew are drawn again.
    @MainActor
    static func live(_ env: AppEnvironment) -> AvatarPictures {
        let revision = AvatarRevision(env.avatars)
        return AvatarPictures(
            image: { account, jid in
                _ = revision.count
                guard let account = try? BareJID(account), let jid = try? BareJID(chat: jid),
                      let picture = env.avatars.image(for: jid, account: account)
                else { return nil }
                #if os(iOS)
                return Image(uiImage: picture)
                #else
                return Image(nsImage: picture)
                #endif
            },
            request: { account, jid in
                guard let account = try? BareJID(account), let jid = try? BareJID(chat: jid) else { return }
                await env.avatars.request(jid, account: account)
            }
        )
    }
}

/// Moves with every change of the avatar layer, for the views that read it.
@MainActor
@Observable
final class AvatarRevision {
    private(set) var count = 0
    @ObservationIgnored private var watch: AnyCancellable?

    init(_ avatars: AvatarService) {
        // objectWillChange comes before the change: count moves after it.
        watch = avatars.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.count += 1 }
    }
}
