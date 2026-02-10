import Foundation
import WebRTC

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
