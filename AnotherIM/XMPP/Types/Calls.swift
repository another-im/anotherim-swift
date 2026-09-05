import AnotherXMPPC
import Foundation

struct XMPPCallMedia: OptionSet, Equatable, Sendable {
    let rawValue: UInt32

    static let audio = XMPPCallMedia(rawValue: 1 << 0)
    static let video = XMPPCallMedia(rawValue: 1 << 1)
}

enum XMPPCallHistoryDirection: Equatable {
    case outgoing
    case incoming
    case unknown

    init(_ value: axc_call_history_direction_t) {
        switch value {
        case AXC_CALL_HISTORY_DIRECTION_OUTGOING:
            self = .outgoing

        case AXC_CALL_HISTORY_DIRECTION_INCOMING:
            self = .incoming

        default:
            self = .unknown
        }
    }
}

enum XMPPCallHistoryOutcome: Equatable {
    case completed
    case missed
    case declined
    case busy
    case noAnswer
    case cancelled
    case failed
    case answeredElsewhere
    case unknown

    init(_ value: axc_call_history_outcome_t) {
        switch value {
        case AXC_CALL_HISTORY_OUTCOME_COMPLETED:
            self = .completed

        case AXC_CALL_HISTORY_OUTCOME_MISSED:
            self = .missed

        case AXC_CALL_HISTORY_OUTCOME_DECLINED:
            self = .declined

        case AXC_CALL_HISTORY_OUTCOME_BUSY:
            self = .busy

        case AXC_CALL_HISTORY_OUTCOME_NO_ANSWER:
            self = .noAnswer

        case AXC_CALL_HISTORY_OUTCOME_CANCELLED:
            self = .cancelled

        case AXC_CALL_HISTORY_OUTCOME_FAILED:
            self = .failed

        case AXC_CALL_HISTORY_OUTCOME_ANSWERED_ELSEWHERE:
            self = .answeredElsewhere

        default:
            self = .unknown
        }
    }
}

struct XMPPCallHistoryItem: Equatable {
    let sessionID: String
    let peerJID: BareJID
    let direction: XMPPCallHistoryDirection
    let media: XMPPCallMedia
    let startedAt: Int64
    let connectedAt: Int64?
    let endedAt: Int64
    let outcome: XMPPCallHistoryOutcome
    let seen: Bool
}

struct XMPPCallHistoryCursor: Equatable {
    let startedAt: Int64
    let sessionID: String
}

struct XMPPCallHistoryPage: Equatable {
    let items: [XMPPCallHistoryItem]
    let hasMore: Bool
    let before: XMPPCallHistoryCursor?
    let unseenMissedCount: UInt64
}

struct XMPPCallFeatures: OptionSet, Equatable, Sendable {
    let rawValue: UInt32

    static let iceUDP = XMPPCallFeatures(rawValue: 1 << 0)
    static let dtlsSRTP = XMPPCallFeatures(rawValue: 1 << 1)
    static let bundle = XMPPCallFeatures(rawValue: 1 << 2)
    static let rtcpFeedback = XMPPCallFeatures(rawValue: 1 << 3)
    static let rtpHeaderExtensions = XMPPCallFeatures(rawValue: 1 << 4)

    static let webRTC: XMPPCallFeatures = [
        .iceUDP,
        .dtlsSRTP,
        .bundle,
        .rtcpFeedback,
        .rtpHeaderExtensions
    ]
}

enum XMPPCallEventKind: Equatable, Sendable {
    case stateChanged
    case remoteDescription
    case remoteCandidate
    case externalServices
    case unknown
}

enum XMPPCallDescriptionType: Equatable, Sendable {
    case offer
    case answer
    case unknown
}

enum XMPPCallState: Equatable, Sendable {
    case none
    case outgoingProposed
    case incomingProposed
    case ringing
    case proceeded
    case negotiating
    case signalingEstablished
    case terminating
    case ended
    case unknown
}

enum XMPPCallMediaState: Equatable, Sendable {
    case new
    case checking
    case connected
    case disconnected
    case failed
    case closed
    case unknown
}

enum XMPPCallReason: Equatable, Sendable {
    case none
    case success
    case busy
    case decline
    case cancel
    case connectivityError
    case failedApplication
    case generalError
    case timeout
    case unsupportedApplications
    case unknown
}

enum XMPPCallExternalServiceType: Equatable, Sendable {
    case stun
    case turn
    case unknown
}

enum XMPPCallExternalServiceTransport: Equatable, Sendable {
    case unspecified
    case udp
    case tcp
    case unknown
}

struct XMPPCallExternalService: Equatable, Sendable {
    let type: XMPPCallExternalServiceType
    let transport: XMPPCallExternalServiceTransport
    let host: String
    let port: UInt16
    let restricted: Bool
    let expiresAt: Date?
    let username: String?
    let password: String?

    var isUsable: Bool {
        guard expiresAt.map({ $0 > Date() }) ?? true else { return false }
        return !restricted || (username?.isEmpty == false && password?.isEmpty == false)
    }
}

struct XMPPCallEvent: Equatable, Sendable {
    let kind: XMPPCallEventKind
    let state: XMPPCallState
    let mediaState: XMPPCallMediaState
    let descriptionType: XMPPCallDescriptionType
    let reason: XMPPCallReason
    let media: XMPPCallMedia
    let sessionID: String?
    let peerJID: String?
    let selectedFullJID: String?
    let selectedHere: Bool
    let sdp: String?
    let candidate: String?
    let mid: String?
    let mLineIndex: Int32
    let services: [XMPPCallExternalService]
}

extension XMPPCallDescriptionType {
    var cValue: axc_call_description_type_t {
        switch self {
        case .offer:
            AXC_CALL_DESCRIPTION_OFFER

        case .answer:
            AXC_CALL_DESCRIPTION_ANSWER

        case .unknown:
            AXC_CALL_DESCRIPTION_OFFER
        }
    }
}

extension XMPPCallMediaState {
    var cValue: axc_call_media_state_t {
        switch self {
        case .new:
            AXC_CALL_MEDIA_STATE_NEW

        case .checking:
            AXC_CALL_MEDIA_STATE_CHECKING

        case .connected:
            AXC_CALL_MEDIA_STATE_CONNECTED

        case .disconnected:
            AXC_CALL_MEDIA_STATE_DISCONNECTED

        case .failed:
            AXC_CALL_MEDIA_STATE_FAILED

        case .closed:
            AXC_CALL_MEDIA_STATE_CLOSED

        case .unknown:
            AXC_CALL_MEDIA_STATE_FAILED
        }
    }
}

extension XMPPCallReason {
    var cValue: axc_call_reason_t {
        switch self {
        case .none:
            AXC_CALL_REASON_NONE

        case .success:
            AXC_CALL_REASON_SUCCESS

        case .busy:
            AXC_CALL_REASON_BUSY

        case .decline:
            AXC_CALL_REASON_DECLINE

        case .cancel:
            AXC_CALL_REASON_CANCEL

        case .connectivityError:
            AXC_CALL_REASON_CONNECTIVITY_ERROR

        case .failedApplication:
            AXC_CALL_REASON_FAILED_APPLICATION

        case .generalError:
            AXC_CALL_REASON_GENERAL_ERROR

        case .timeout:
            AXC_CALL_REASON_TIMEOUT

        case .unsupportedApplications:
            AXC_CALL_REASON_UNSUPPORTED_APPLICATIONS

        case .unknown:
            AXC_CALL_REASON_GENERAL_ERROR
        }
    }
}
