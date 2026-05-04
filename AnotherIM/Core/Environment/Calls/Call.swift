import Foundation

struct CallSessionIdentity: Equatable, Hashable {
    let callId: UUID
    let sid: String
    let ownerBareJid: String
    let peerJid: String
}

struct Call: Equatable {
    enum Status: Int, Equatable {
        case prepared = 0
        case reported = 1
        case ringing = 2
        case connecting = 3
        case connected = 4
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
