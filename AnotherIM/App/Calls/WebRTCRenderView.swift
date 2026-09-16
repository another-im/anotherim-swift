import SwiftUI
@preconcurrency import WebRTC

struct WebRTCRenderView: UIViewRepresentable {
    final class Coordinator {
        let registry: VideoRendererRegistry
        let kind: VideoRendererRegistry.Kind

        init(registry: VideoRendererRegistry, kind: VideoRendererRegistry.Kind) {
            self.registry = registry
            self.kind = kind
        }
    }

    let registry: VideoRendererRegistry
    let kind: VideoRendererRegistry.Kind
    let mirrored: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(registry: registry, kind: kind)
    }

    func makeUIView(context _: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.clipsToBounds = true
        view.videoContentMode = .scaleAspectFill
        registry.install(view, kind: kind)
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context _: Context) {
        view.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.registry.remove(view, kind: coordinator.kind)
    }
}
