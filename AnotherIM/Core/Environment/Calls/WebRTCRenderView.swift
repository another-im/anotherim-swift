import SwiftUI
import WebRTC

// MARK: Global object for storing renderers
@MainActor
enum VideoRenderRegistry {
    weak static var local: RTCMTLVideoView?
    weak static var remote: RTCMTLVideoView?
}

struct RTCMTLRendererView: UIViewRepresentable {
    enum Kind {
        case local
        case remote
    }

    let kind: Kind
    let isMirrored: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        if let view = context.coordinator.view {
            return view
        }

        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill
        view.clipsToBounds = true

        switch kind {
        case .local:
            VideoRenderRegistry.local = view

        case .remote:
            VideoRenderRegistry.remote = view
        }

        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context _: Context) {
        view.videoContentMode = .scaleAspectFill
        view.transform = isMirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    final class Coordinator {
        var view: RTCMTLVideoView?
    }
}
