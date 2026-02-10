import Foundation

typealias CallID = UUID

struct Call: Sendable, Equatable {
    enum Status: Equatable, Sendable {
        case prepared
        case connecting
        case connected
    }

    enum Direction: Equatable, Sendable {
        case incoming
        case outgoing
    }

    enum Media {
        case audio
        case video
    }

    let callId: CallID
    let peer: String
    let name: String
    let media: Media
    var status: Status
}
