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
    case rosterChanged(RosterSnapshot)
    case presenceChanged(PresenceRosterSnapshot)
    case subscriptionRequest(BareJID)
    case subscriptionApproved(BareJID)
    case subscriptionRemoved(BareJID)
    case nickChanged(NickSnapshot)
    case avatarChanged(jid: BareJID, avatar: AvatarSnapshot?)
    case vCardChanged(jid: BareJID, vCard: VCardSnapshot?)
    case bookmarksChanged([BookmarkSnapshot])
    case registrationChallenge(RegistrationChallenge)
    case registrationSucceeded(RegistrationSuccess)
    case registrationFailed(XMPPError)
    case actionResult(XMPPActionResult)
    case lifecycleChanged(XMPPConnectionState)
    case ignored(type: UInt32)
}

struct XMPPEvent: Equatable, Sendable {
    let clientID: XMPPClientID
    let account: BareJID?
    let sequence: UInt64
    let kind: XMPPEventKind

    init(
        clientID: XMPPClientID,
        account: BareJID? = nil,
        sequence: UInt64,
        kind: XMPPEventKind
    ) {
        self.clientID = clientID
        self.account = account
        self.sequence = sequence
        self.kind = kind
    }
}
