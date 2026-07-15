import SwiftUI
import WebRTC

@MainActor
enum VideoRenderRegistry {
    weak static var local: RTCMTLVideoView?
    weak static var remote: RTCMTLVideoView?
}

struct WebRTCRenderView: UIViewRepresentable {
    enum Kind {
        case local
        case remote
    }

    let kind: Kind
    let mirrored: Bool

    func makeUIView(context _: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.clipsToBounds = true
        view.videoContentMode = .scaleAspectFill

        switch kind {
        case .local:
            VideoRenderRegistry.local = view

        case .remote:
            VideoRenderRegistry.remote = view
        }

        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context _: Context) {
        view.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }
}
