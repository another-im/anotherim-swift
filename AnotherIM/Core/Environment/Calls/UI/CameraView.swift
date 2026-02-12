import SwiftUI
import WebRTC

struct WebRTCMetalVideoView: UIViewRepresentable {
    let kind: CallVideoKind
    @ObservedObject var bridge: CallVideoBridge

    var isMirrored: Bool
    var videoContentMode: UIView.ContentMode

    init(
        kind: CallVideoKind,
        bridge: CallVideoBridge,
        isMirrored: Bool = false,
        videoContentMode: UIView.ContentMode = .scaleAspectFill
    ) {
        self.kind = kind
        self.bridge = bridge
        self.isMirrored = isMirrored
        self.videoContentMode = videoContentMode
    }

    func makeUIView(context _: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = videoContentMode
        view.clipsToBounds = true

        if isMirrored {
            view.transform = CGAffineTransform(scaleX: -1, y: 1)
        }

        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context _: Context) {
        // SwiftUI can call updite many times, this method should be indempotent
        bridge.attach(kind, to: uiView)
    }

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.detach(uiView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(kind: kind, bridge: bridge)
    }

    final class Coordinator {
        private let kind: CallVideoKind
        private let bridge: CallVideoBridge

        init(kind: CallVideoKind, bridge: CallVideoBridge) {
            self.kind = kind
            self.bridge = bridge
        }

        @MainActor func detach(_ view: RTCMTLVideoView) {
            bridge.detach(kind, from: view)
        }
    }
}

// ============================================================================
// ============================================================================

// struct CameraView: View {
//     @StateObject var webRTCViewModel = WebRTCViewModel()
//
//     var body: some View {
//         VStack {
//             WebRTCView(viewModel: webRTCViewModel)
//         }
//     }
// }
//
// class WebRTCViewModel: NSObject, ObservableObject {
//     let rtcClient = RTCClient()
//
//     @Published var rtcVideoTrack: RTCVideoTrack?
//
//     override init() {
//         super.init()
//
//         rtcClient.delegate = self
//         rtcClient.startCapture()
//     }
// }
//
// extension WebRTCViewModel: RTCClientDelegate {
//     func rtcClient(_: RTCClient, didReceiveVideoTrack videoTrack: RTCVideoTrack) {
//         DispatchQueue.main.async {
//             self.rtcVideoTrack = videoTrack
//         }
//     }
// }
//
// struct WebRTCView: UIViewRepresentable {
//     @ObservedObject var viewModel: WebRTCViewModel
//
//     func makeUIView(context _: Context) -> RTCVideoRenderer {
//         let videoView = RTCVideoRenderer(frame: .zero)
//         videoView.contentMode = .scaleAspectFit
//         viewModel.rtcVideoTrack?.add(videoView)
//         return videoView
//     }
//
//     func updateUIView(_ uiView: RTCVideoRenderer, context _: Context) {
//         // Update track if it has changed
//         viewModel.rtcVideoTrack?.add(uiView)
//     }
// }

// ============================================================================
// ============================================================================
// struct RTCVideoView: UIViewRepresentable {
//     let onView: (RTCMTLVideoView) -> Void
//
//     func makeUIView(context _: Context) -> RTCMTLVideoView {
//         let view = RTCMTLVideoView(frame: .zero)
//         view.videoContentMode = .scaleAspectFill
//         onView(view)
//         return view
//     }
//
//     func updateUIView(_: RTCMTLVideoView, context _: Context) {}
// }

// ============================================================================
// import UIKit
// import WebRTC
//
// @MainActor
// public final class CallVideoView: UIView {
//     public let viewId: ViewID
//
//     fileprivate var renderer: RTCVideoRenderer? {
//         metalView
//     }
//
//     private let metalView: RTCMTLVideoView
//
//     override public init(frame: CGRect) {
//         viewId = ViewID()
//         metalView = RTCMTLVideoView(frame: .zero)
//         super.init(frame: frame)
//         install()
//     }
//
//     public required init?(coder: NSCoder) {
//         viewId = ViewID()
//         metalView = RTCMTLVideoView(frame: .zero)
//         super.init(coder: coder)
//         install()
//     }
//
//     private func install() {
//         metalView.videoContentMode = .scaleAspectFill
//         metalView.translatesAutoresizingMaskIntoConstraints = false
//
//         addSubview(metalView)
//
//         NSLayoutConstraint.activate([
//             metalView.leadingAnchor.constraint(equalTo: leadingAnchor),
//             metalView.trailingAnchor.constraint(equalTo: trailingAnchor),
//             metalView.topAnchor.constraint(equalTo: topAnchor),
//             metalView.bottomAnchor.constraint(equalTo: bottomAnchor)
//         ])
//     }
// }
//
// @MainActor
// extension CallVideoView {
//     var internalRenderer: RTCVideoRenderer {
//         metalView
//     }
// }
//
// ===========================================================================
// ===========================================================================
// ===========================================================================
// ===========================================================================

//
//
//
