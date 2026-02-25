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

    func makeUIView(context _: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill

        Task { @MainActor in
            switch kind {
            case .local:
                VideoRenderRegistry.local = view

            case .remote:
                VideoRenderRegistry.remote = view
            }
        }
        return view
    }

    func updateUIView(_: RTCMTLVideoView, context _: Context) {}
}
