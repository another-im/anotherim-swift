import Foundation
@preconcurrency import WebRTC

/// The delegate of one `RTCPeerConnection`, bound to the backend's `pc`
/// handle and a generation the wrapper checks, so an event from a
/// connection that was closed and recreated under the same handle is dropped.
final class WebRTCPeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    weak var wrapper: WebRTCWrapper?
    let context: WebRTCCallbackContext

    init(wrapper: WebRTCWrapper, context: WebRTCCallbackContext) {
        self.wrapper = wrapper
        self.context = context
        super.init()
    }

    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard let wrapper else { return }
        let sdp = candidate.sdp
        let mid = candidate.sdpMid ?? ""
        let context = context
        Task {
            await wrapper.localCandidate(sdp: sdp, mid: mid, context: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        guard let wrapper else { return }
        let state = WebRTCWrapper.connectionStateName(newState)
        let context = context
        Task {
            await wrapper.connectionChanged(state, context: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        guard let wrapper else { return }
        let state = WebRTCWrapper.gatheringStateName(newState)
        let context = context
        Task {
            await wrapper.gatheringChanged(state, context: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        guard let wrapper else { return }
        let box = RTCTransceiverBox(transceiver)
        let context = context
        Task {
            await wrapper.remoteTrackAppeared(box, context: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams _: [RTCMediaStream]) {
        guard let wrapper else { return }
        let box = RTCReceiverBox(rtpReceiver)
        let context = context
        Task {
            await wrapper.remoteReceiverAdded(box, context: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver) {
        guard let wrapper else { return }
        let box = RTCReceiverBox(rtpReceiver)
        let context = context
        Task {
            await wrapper.remoteReceiverRemoved(box, context: context)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange _: RTCSignalingState) {}
    func peerConnection(_: RTCPeerConnection, didChange _: RTCIceConnectionState) {}
    func peerConnection(_: RTCPeerConnection, didAdd _: RTCMediaStream) {}
    func peerConnection(_: RTCPeerConnection, didRemove _: RTCMediaStream) {}
    func peerConnection(_: RTCPeerConnection, didRemove _: [RTCIceCandidate]) {}
    func peerConnectionShouldNegotiate(_: RTCPeerConnection) {}
    func peerConnection(_: RTCPeerConnection, didOpen _: RTCDataChannel) {}
}

/// WebRTC objects crossing into the actor; the framework is not annotated
/// for Swift concurrency, and these are only ever touched inside the actor.
final class RTCTransceiverBox: @unchecked Sendable {
    let value: RTCRtpTransceiver

    init(_ value: RTCRtpTransceiver) {
        self.value = value
    }
}

final class RTCReceiverBox: @unchecked Sendable {
    let value: RTCRtpReceiver

    init(_ value: RTCRtpReceiver) {
        self.value = value
    }
}
