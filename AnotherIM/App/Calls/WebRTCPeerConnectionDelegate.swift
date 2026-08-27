import Foundation
@preconcurrency import WebRTC

final class WebRTCPeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    weak var wrapper: WebRTCWrapper?
    private let callbackContext: WebRTCCallbackContext

    init(wrapper: WebRTCWrapper, callbackContext: WebRTCCallbackContext) {
        self.wrapper = wrapper
        self.callbackContext = callbackContext
        super.init()
    }

    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard let wrapper else { return }
        let ice = WebRTCWrapper.ICE(candidate)
        let context = callbackContext
        Task {
            await wrapper.localCandidate(ice, callbackContext: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        guard let wrapper else { return }
        let state = WebRTCWrapper.ConnectionState(state)
        let context = callbackContext
        Task {
            await wrapper.connectionChanged(state, callbackContext: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didAdd _: RTCMediaStream) {
        refreshRemoteVideo()
    }

    func peerConnection(_: RTCPeerConnection, didRemove _: RTCMediaStream) {
        refreshRemoteVideo()
    }

    func peerConnection(_: RTCPeerConnection, didStartReceivingOn _: RTCRtpTransceiver) {
        refreshRemoteVideo()
    }

    func peerConnection(_: RTCPeerConnection, didChange _: RTCSignalingState) {}
    func peerConnection(_: RTCPeerConnection, didChange _: RTCIceConnectionState) {}
    func peerConnection(_: RTCPeerConnection, didChange _: RTCIceGatheringState) {}
    func peerConnection(_: RTCPeerConnection, didRemove _: [RTCIceCandidate]) {}
    func peerConnectionShouldNegotiate(_: RTCPeerConnection) {}
    func peerConnection(_: RTCPeerConnection, didOpen _: RTCDataChannel) {}

    private func refreshRemoteVideo() {
        guard let wrapper else { return }
        let context = callbackContext
        Task {
            await wrapper.refreshRemoteVideo(callbackContext: context)
        }
    }
}
