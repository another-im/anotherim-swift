import Foundation
import WebRTC

// MARK: - Session/Candidates
extension WebRTCWrapper {
    struct SdpDTO: Sendable {
        enum Kind: String, Sendable {
            case offer
            case answer
        }

        let kind: Kind
        let sdp: String

        static func fromRTC(_ descr: RTCSessionDescription) -> SdpDTO {
            SdpDTO(
                kind: descr.type == .offer ? .offer : .answer,
                sdp: descr.sdp
            )
        }

        func toRTC() -> RTCSessionDescription {
            let type: RTCSdpType = kind == .offer ? .offer : .answer
            return RTCSessionDescription(type: type, sdp: sdp)
        }
    }

    struct IceCandidateDTO: Sendable {
        let sdp: String
        let sdpMid: String?
        let sdpMLineIndex: Int32

        static func fromRTC(_ candidate: RTCIceCandidate) -> IceCandidateDTO {
            IceCandidateDTO(
                sdp: candidate.sdp,
                sdpMid: candidate.sdpMid,
                sdpMLineIndex: candidate.sdpMLineIndex
            )
        }

        func toRTC() -> RTCIceCandidate {
            RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
        }
    }
}

// MARK: - Statuses
extension WebRTCWrapper {
    enum SignalingState: String, Sendable {
        case stable
        case haveLocalOffer
        case haveLocalPrAnswer
        case haveRemoteOffer
        case haveRemotePrAnswer
        case closed

        static func fromRTC(_ nativeState: RTCSignalingState) -> SignalingState {
            switch nativeState {
            case .stable:
                .stable

            case .haveLocalOffer:
                .haveLocalOffer

            case .haveLocalPrAnswer:
                .haveLocalPrAnswer

            case .haveRemoteOffer:
                .haveRemoteOffer

            case .haveRemotePrAnswer:
                .haveRemotePrAnswer

            case .closed:
                .closed

            @unknown default:
                .closed
            }
        }
    }

    enum IceConnectionState: String, Sendable {
        case new
        case checking
        case connected
        case completed
        case failed
        case disconnected
        case closed

        static func fromRTC(_ nativeState: RTCIceConnectionState) -> IceConnectionState {
            switch nativeState {
            case .new:
                .new

            case .checking:
                .checking

            case .connected:
                .connected

            case .completed:
                .completed

            case .failed:
                .failed

            case .disconnected:
                .disconnected

            case .closed:
                .closed

            case .count:
                .closed

            @unknown default:
                .closed
            }
        }
    }

    enum PeerConnectionState: String, Sendable {
        case new
        case connecting
        case connected
        case disconnected
        case failed
        case closed

        static func fromRTC(_ nativeState: RTCPeerConnectionState) -> PeerConnectionState {
            switch nativeState {
            case .new:
                .new

            case .connecting:
                .connecting

            case .connected:
                .connected

            case .disconnected:
                .disconnected

            case .failed:
                .failed

            case .closed:
                .closed

            @unknown default:
                .closed
            }
        }
    }

    enum IceGatheringState: String, Sendable {
        case new
        case gathering
        case complete

        static func fromRTC(_ nativeState: RTCIceGatheringState) -> IceGatheringState {
            switch nativeState {
            case .new:
                .new

            case .gathering:
                .gathering

            case .complete:
                .complete

            @unknown default:
                .complete
            }
        }
    }
}
