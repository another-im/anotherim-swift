import Foundation
import WebRTC

enum CallVideoKind {
    case local
    case remote
}

@MainActor
final class CallVideoBridge: ObservableObject {
    typealias Attach = (_ kind: CallVideoKind, _ view: RTCMTLVideoView) -> Void
    typealias Detach = (_ kind: CallVideoKind, _ view: RTCMTLVideoView) -> Void

    private var attachImpl: Attach?
    private var detachImpl: Detach?

    init() {}

    func bind(attach: @escaping Attach, detach: @escaping Detach) {
        attachImpl = attach
        detachImpl = detach
    }

    func unbind() {
        attachImpl = nil
        detachImpl = nil
    }

    func attach(_ kind: CallVideoKind, to view: RTCMTLVideoView) {
        attachImpl?(kind, view)
    }

    func detach(_ kind: CallVideoKind, from view: RTCMTLVideoView) {
        detachImpl?(kind, view)
    }
}
