import SwiftUI
import WebRTC

struct WebRTCameraView: UIViewRepresentable {
    @EnvironmentObject private var callVideoBridge: CallVideoBridge

    let kind: CallVideoKind
    var isMirrored: Bool
    var videoContentMode: UIView.ContentMode

    init(
        kind: CallVideoKind,
        isMirrored: Bool = false,
        videoContentMode: UIView.ContentMode = .scaleAspectFill
    ) {
        self.kind = kind
        self.isMirrored = isMirrored
        self.videoContentMode = videoContentMode
    }

    func makeUIView(context _: Context) -> RTCMTLVideoView {
        let metalView = RTCMTLVideoView(frame: .zero)
        metalView.videoContentMode = videoContentMode
        metalView.clipsToBounds = true

        if isMirrored {
            metalView.transform = CGAffineTransform(scaleX: -1, y: 1)
        }

        callVideoBridge.attach(kind, to: metalView)

        return metalView
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context _: Context) {
        callVideoBridge.attach(kind, to: uiView)
    }

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        Task { @MainActor in
            coordinator.detach(view: uiView)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(kind: kind, callVideoBridge: callVideoBridge)
    }

    final class Coordinator {
        private let kind: CallVideoKind
        private let callVideoBridge: CallVideoBridge

        init(kind: CallVideoKind, callVideoBridge: CallVideoBridge) {
            self.kind = kind
            self.callVideoBridge = callVideoBridge
        }

        @MainActor func detach(view: RTCMTLVideoView) {
            callVideoBridge.detach(kind, from: view)
        }
    }
}
