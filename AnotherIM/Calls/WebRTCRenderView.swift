import SwiftUI
@preconcurrency import WebRTC

struct WebRTCRenderView {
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
}

#if os(iOS)
extension WebRTCRenderView: UIViewRepresentable {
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
#else
extension WebRTCRenderView: NSViewRepresentable {
    // ponytail: RTCMTLNSVideoView stretches the frame to the view and has no
    // content mode or transform, so no fill and no mirroring on the Mac; a
    // layer-backed renderer of our own if a stretched self-view shows.
    func makeNSView(context _: Context) -> RTCMTLNSVideoView {
        let view = RTCMTLNSVideoView(frame: .zero)
        registry.install(view, kind: kind)
        return view
    }

    func updateNSView(_: RTCMTLNSVideoView, context _: Context) {}

    static func dismantleNSView(_ view: RTCMTLNSVideoView, coordinator: Coordinator) {
        coordinator.registry.remove(view, kind: coordinator.kind)
    }
}
#endif
