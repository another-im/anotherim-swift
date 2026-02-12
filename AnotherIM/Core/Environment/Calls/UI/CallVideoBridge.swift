import Foundation
import WebRTC

enum CallVideoKind {
    case local
    case remote
}

struct CallVideoHandle: Sendable {
    var bind: @Sendable @MainActor (
        _ attach: @escaping (CallVideoKind, RTCMTLVideoView) -> Void,
        _ detach: @escaping (CallVideoKind, RTCMTLVideoView) -> Void
    ) -> Void

    var unbind: @Sendable @MainActor () -> Void
}

@MainActor
final class CallVideoBridge: ObservableObject {
    private var attachImpl: ((CallVideoKind, RTCMTLVideoView) -> Void)?
    private var detachImpl: ((CallVideoKind, RTCMTLVideoView) -> Void)?

    func bind(
        attach: @escaping (CallVideoKind, RTCMTLVideoView) -> Void,
        detach: @escaping (CallVideoKind, RTCMTLVideoView) -> Void
    ) {
        attachImpl = attach
        detachImpl = detach
    }

    func unbind() {
        attachImpl = nil
        detachImpl = nil
    }

    func makeHandle() -> CallVideoHandle {
        CallVideoHandle(
            bind: { [weak self] attach, detach in
                self?.bind(attach: attach, detach: detach)
            },
            unbind: { [weak self] in
                self?.unbind()
            }
        )
    }

    func attach(_ kind: CallVideoKind, to view: RTCMTLVideoView) {
        attachImpl?(kind, view)
    }

    func detach(_ kind: CallVideoKind, from view: RTCMTLVideoView) {
        detachImpl?(kind, view)
    }
}
