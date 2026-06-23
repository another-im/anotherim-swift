import WebRTC

final class WebRTCPeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    weak var wrapper: WebRTCWrapper?

    init(wrapper: WebRTCWrapper) {
        self.wrapper = wrapper
        super.init()
    }

    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let candidate = WebRTCWrapper.Ice.from(candidate)
        Task {
            await wrapper?.localCandidate(candidate)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        let state = WebRTCWrapper.ConnectionState.from(state)
        Task {
            await wrapper?.connectionChanged(state)
        }
    }

    func peerConnection(_: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        Task {
            await wrapper?.refreshRemoteVideo()
        }
    }

    func peerConnection(_: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        Task {
            await wrapper?.refreshRemoteVideo()
        }
    }

    func peerConnection(_: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        Task {
            await wrapper?.refreshRemoteVideo()
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnectionShouldNegotiate(_: RTCPeerConnection) {}
    func peerConnection(_: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
