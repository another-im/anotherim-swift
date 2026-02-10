import SwiftUI
import WebRTC

struct CameraView: View {
    // @StateObject var webRTCViewModel = WebRTCViewModel()

    var body: some View {
        Text("TODO")
        // VStack {
        //     WebRTCView(viewModel: webRTCViewModel)
        // }
    }
}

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
