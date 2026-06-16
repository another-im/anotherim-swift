import another_logger_swift
import Foundation
import WebRTC

// MARK: - Peer connection delegate
final class PeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    let logger: LogSink
    weak var wrapper: WebRTCWrapper?

    // init
    init(wrapper: WebRTCWrapper, logger: LogSink) {
        self.logger = logger
        self.wrapper = wrapper
        super.init()
    }

    // media
    func peerConnection(_: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        logger.log("", .debug, "peer connection did add stream", ["stream": "\(stream)"], nil)
        guard let wrapper else { return }
        Task { @MainActor in
            await wrapper.refreshRemoteMedia()
        }
    }

    func peerConnection(_: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        logger.log("", .debug, "peer connection did remove stream", ["stream": "\(stream)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
        Task { @MainActor in
            await wrapper.refreshRemoteMedia()
        }
    }

    // ice
    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        logger.log("", .debug, "peer connection generates candidate", ["candidate": "\(candidate)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
        let dto = WebRTCWrapper.IceCandidateDTO.fromRTC(candidate)
        Task {
            await wrapper.localCandidateGenerated(candidate: dto)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        let state = WebRTCWrapper.IceConnectionState.fromRTC(state)
        logger.log("", .debug, "peer connection state changed", ["state": "\(state.rawValue)"], nil)
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCIceGatheringState) {
        let state = WebRTCWrapper.IceGatheringState.fromRTC(state)
        logger.log("", .debug, "peer gathering state changed", ["state": "\(state.rawValue)"], nil)
    }

    func peerConnection(_: RTCPeerConnection, didRemove candidate: [RTCIceCandidate]) {
        logger.log("", .debug, "peer connection did remove candidate", ["candidate": "\(candidate)"], nil)
    }

    // connection
    func peerConnection(_: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        let state = WebRTCWrapper.PeerConnectionState.fromRTC(state)
        logger.log("", .debug, "peer connection state changed", ["state": "\(state.rawValue)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
        Task {
            await wrapper.peerConnectionStateChanged(state)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCSignalingState) {
        let state = WebRTCWrapper.SignalingState.fromRTC(state)
        logger.log("", .debug, "peer signaling state changed", ["state": "\(state.rawValue)"], nil)
    }

    func peerConnectionShouldNegotiate(_: RTCPeerConnection) {
        logger.log("", .debug, "peer connection 'should negotiate' received", nil, nil)
    }

    func peerConnection(_: RTCPeerConnection, didOpen channel: RTCDataChannel) {
        logger.log("", .debug, "peer connection did open channel", ["channel": "\(channel)"], nil)
    }
}
