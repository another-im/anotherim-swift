import Foundation

struct CallSessionIdentity: Equatable, Hashable {
    let callId: UUID
    let sid: String
    let ownerBareJid: String
    let peerJid: String
}

struct Call: Equatable {
    enum Status: Int, Equatable {
        case preparing = 0
        case prepared = 1
        case reported = 2
        case ringing = 3
        case connecting = 4
        case connected = 5
        case finished = 20
    }

    enum Direction: Equatable {
        case incoming
        case outgoing
    }

    enum Media: String {
        case audio
        case video
    }

    enum VideoRoute {
        case front
        case back
    }

    enum FinishReason {
        case none
        case ended
        case retracted
        case busy
        case connectivityError
        case securityError
        case permissionDenied
    }

    let callId: UUID
    let sid: String
    let ownerBareJid: String
    let peer: String
    let name: String
    let media: Media
    let direction: Direction
    var status: Status

    var isMuted: Bool = false
    var speakerEnabled: Bool = false

    var isVideoEnabled: Bool = false
    var videoRoute: VideoRoute = .front

    var isRemoteVideoAvailable: Bool = false
    var isLocalVideoAvailable: Bool = false

    var finishReason: FinishReason = .none
    var isKnownToCallKit: Bool = false
    var isCallKitEndRequested: Bool = false
}

extension Call {
    var session: CallSessionIdentity {
        CallSessionIdentity(
            callId: callId,
            sid: sid,
            ownerBareJid: ownerBareJid,
            peerJid: peer
        )
    }

    func withUpdatedFinishReason(_ finishReason: FinishReason) -> Self {
        var copy = self
        copy.finishReason = finishReason
        return copy
    }
}
