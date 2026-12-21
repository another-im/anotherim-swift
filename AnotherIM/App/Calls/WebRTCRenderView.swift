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
        if let rotation = Self.pinnedRotation(kind, phone: Self.isPhone) {
            view.rotationOverride = NSNumber(value: rotation.rawValue)
        }
        registry.install(view, kind: kind)
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context _: Context) {
        view.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    /// the iPhone's interface stays portrait, so its self view stays with the phone's body, as a mirror does: every
    /// frame drawn as the capturer tags one taken upright (RTCCameraVideoCapturer: portrait is 90, front and back
    /// camera alike). what is sent keeps its own rotation; the iPad and the Mac turn their interface and keep theirs
    static func pinnedRotation(_ kind: VideoRendererRegistry.Kind, phone: Bool) -> RTCVideoRotation? {
        kind == .local && phone ? ._90 : nil
    }

    @MainActor static var isPhone: Bool {
        !ProcessInfo.processInfo.isMacCatalystApp && UIDevice.current.userInterfaceIdiom == .phone
    }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.registry.remove(view, kind: coordinator.kind)
    }
}
