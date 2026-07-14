import Foundation

struct XMPPActionResult: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case accepted
        case completed
        case failed
        case cancelled
        case unknown
    }

    let operationID: XMPPOperationID
    let actionType: UInt32
    let status: Status
    let error: XMPPError?
}

enum XMPPEventKind: Equatable, Sendable {
    case started
    case stopped
    case error(XMPPError)
    case disconnected(XMPPError?)
    case certificateChallenge(CertificateChallenge)
    case tlsConnected
    case saslSucceeded
    case saslFailed(XMPPError)
    case bound
    case sessionReady
    case initialSyncComplete
    case registrationChallenge(RegistrationChallenge)
    case registrationSucceeded(RegistrationSuccess)
    case registrationFailed(XMPPError)
    case actionResult(XMPPActionResult)
    case lifecycleChanged(XMPPConnectionState)
    case ignored(type: UInt32)
}

struct XMPPEvent: Equatable, Sendable {
    let clientID: XMPPClientID
    let sequence: UInt64
    let kind: XMPPEventKind
}
