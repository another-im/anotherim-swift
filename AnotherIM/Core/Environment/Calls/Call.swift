import Foundation

struct Call: Sendable, Equatable {
    enum Status: Int, Equatable, Sendable {
        case prepared = 0
        case reported = 1
        case ringing = 2
        case connecting = 3
        case connected = 4
        case finished = 20
    }

    enum Direction: Equatable, Sendable {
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
    }

    let callId: UUID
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
}
