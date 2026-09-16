import Foundation

struct CallSessionIdentity: Equatable, Hashable, Sendable {
    let callID: UUID
    let sessionID: String
}

struct Call: Equatable, Identifiable {
    enum Direction: Equatable {
        case incoming
        case outgoing
    }

    enum SignalingOrigin: Equatable {
        case jmi
        case directJingle
    }

    struct RemoteDescription: Equatable {
        let type: XMPPCallDescriptionType
        let sdp: String
    }

    enum Media: Equatable {
        case audio
        case video

        var xmpp: XMPPCallMedia {
            switch self {
            case .audio: .audio
            case .video: [.audio, .video]
            }
        }
    }

    enum Phase: Equatable {
        case preparing
        case calling
        case ringing
        case connecting
        case connected
        case reconnecting
        case ending
        case finished(FinishReason)
    }

    enum FinishReason: Equatable {
        case ended
        case busy
        case declined
        case cancelled
        case timeout
        case unsupported
        case connectivityError
        case applicationError
        case identityUntrusted
        case permissionDenied
        case callKitFailed
        case accountUnavailable
        case answeredElsewhere

        var keepsScreenVisible: Bool {
            switch self {
            case .ended, .cancelled, .answeredElsewhere: false
            default: true
            }
        }

        var permitsRetry: Bool {
            switch self {
            case .ended: false
            default: true
            }
        }
    }

    let id: UUID
    var sessionID: String?
    var startOperationID: XMPPOperationID?
    let owner: BareJID
    let peer: BareJID
    let name: String
    let direction: Direction
    let media: Media
    var phase: Phase
    var signalingOrigin: SignalingOrigin = .jmi
    var pendingRemoteDescription: RemoteDescription?
    var signalingState: XMPPCallState = .none
    var mediaState: XMPPCallMediaState = .new
    var connectedAt: Date?
    var finishedAt: Date?
    var localFailureReason: FinishReason?
    var isMuted = false
    var isSpeakerEnabled = false
    var isVideoEnabled = false
    var isLocalVideoAvailable = false
    var isRemoteVideoAvailable = false
    var isKnownToCallKit = false
    var isCallKitStartRequested = false
    var isAnswered = false
    var isWebRTCStarted = false
    var isInitialOfferRequested = false
    var isLocalDescriptionPending = false
    var isLocalDescriptionSubmitted = false
    var isCallKitEndRequested = false
    var cancelBeforeSession = false

    var session: CallSessionIdentity? {
        sessionID.map { CallSessionIdentity(callID: id, sessionID: $0) }
    }

    var isVideo: Bool {
        media == .video
    }

    var requiresJMIProceed: Bool {
        signalingOrigin == .jmi
    }

    var shouldDeferRemoteMedia: Bool {
        direction == .incoming && signalingOrigin == .directJingle && !isAnswered
    }

    var isIncomingRinging: Bool {
        direction == .incoming && !isAnswered
    }

    var isEndingOrFinished: Bool {
        switch phase {
        case .ending, .finished: true
        default: false
        }
    }

    var needsOutgoingSignalingStart: Bool {
        direction == .outgoing &&
            isKnownToCallKit &&
            sessionID == nil &&
            startOperationID == nil &&
            !isEndingOrFinished
    }

    func acceptsSignalingEvent(_ state: XMPPCallState) -> Bool {
        state == .ended || !isEndingOrFinished
    }
}
