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
        case ending = 10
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
        case acceptedElsewhere
        case busy
        case connectivityError
        case securityError
        case permissionDenied
        case callKitFailed
    }

    let callId: UUID
    let sid: String
    let ownerBareJid: String
    let peer: String
    let name: String
    let media: Media
    let direction: Direction
    var status: Status

    var connectedAt: Date?
    var finishedAt: Date?

    var isMuted: Bool = false
    var speakerEnabled: Bool = false

    var isVideoEnabled: Bool = false
    var videoRoute: VideoRoute = .front

    var isRemoteVideoAvailable: Bool = false
    var isLocalVideoAvailable: Bool = false

    var finishReason: FinishReason = .none
    var isKnownToCallKit: Bool = false

    var isCallKitStartRequested: Bool = false
    var isCallKitEndRequested: Bool = false
    var statusBeforeEnding: Status?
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

    var terminalDecisionStatus: Status {
        statusBeforeEnding ?? status
    }

    var isEndingOrFinished: Bool {
        status == .ending || status == .finished
    }

    func withUpdatedStatus(_ status: Status) -> Self {
        var copy = self
        copy.status = status
        return copy
    }

    func withConnectedStatus(now: Date = Date()) -> Self {
        var copy = self
        copy.status = .connected

        if copy.connectedAt == nil {
            copy.connectedAt = now
        }

        return copy
    }

    func withUpdatedFinishReason(_ finishReason: FinishReason) -> Self {
        var copy = self
        copy.finishReason = finishReason
        return copy
    }

    func withEndingStatus() -> Self {
        guard status != .ending, status != .finished else {
            return self
        }

        var copy = self
        copy.statusBeforeEnding = status
        copy.status = .ending
        return copy
    }

    func withTerminalReason(_ finishReason: FinishReason, now: Date = Date()) -> Self {
        var copy = self
        copy.status = .finished
        copy.finishReason = finishReason
        if copy.finishedAt == nil {
            copy.finishedAt = now
        }
        return copy
    }
}
