import another_xmpp
import Foundation

struct CallSessionIdentity: Equatable {
    let callId: UUID
    let sid: String
}

struct Call: Equatable, Identifiable {
    enum Direction: Equatable {
        case incoming
        case outgoing
    }

    enum Phase: Equatable {
        case preparing
        case ringing
        case connecting
        case connected
        case ending
        case finished(FinishReason)
    }

    enum FinishReason: Equatable {
        case ended
        case busy
        case retracted
        case acceptedElsewhere
        case permissionDenied
        case failed
    }

    let id: UUID
    let sid: String
    let owner: BareJID
    let peer: BareJID
    let name: String
    let direction: Direction
    let media: JingleMedia
    var phase: Phase
    var connectedAt: Date?
    var isMuted = false
    var isSpeakerEnabled = false
    var isVideoEnabled = false
    var isLocalVideoAvailable = false
    var isRemoteVideoAvailable = false

    var session: CallSessionIdentity {
        CallSessionIdentity(callId: id, sid: sid)
    }

    var isIncomingRinging: Bool {
        direction == .incoming && phase == .ringing
    }

    var isVideo: Bool {
        media == .video
    }
}
