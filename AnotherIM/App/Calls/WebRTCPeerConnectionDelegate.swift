import Foundation
@preconcurrency import WebRTC

final class WebRTCPeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    weak var wrapper: WebRTCWrapper?

    init(wrapper: WebRTCWrapper) {
        self.wrapper = wrapper
        super.init()
    }

    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard let wrapper else { return }
        let ice = WebRTCWrapper.ICE(candidate)
        Task {
            await wrapper.localCandidate(ice)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        guard let wrapper else { return }
        let state = WebRTCWrapper.ConnectionState(state)
        Task {
            await wrapper.connectionChanged(state)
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
        Task {
            await wrapper.refreshRemoteVideo()
        }
    }
}
