import Foundation

struct XMPPActionResult: Equatable {
    enum Status: Equatable {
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
    let messageIdentifier: String?
    let sessionID: String?

    init(
        operationID: XMPPOperationID,
        actionType: UInt32,
        status: Status,
        error: XMPPError?,
        messageIdentifier: String? = nil,
        sessionID: String? = nil
    ) {
        self.operationID = operationID
        self.actionType = actionType
        self.status = status
        self.error = error
        self.messageIdentifier = messageIdentifier
        self.sessionID = sessionID
    }
}

struct XMPPAvatarHTTPRequest: Equatable, Sendable {
    let requestID: UInt64
    let jid: BareJID
    let url: String
    let expectedByteCount: Int
}

enum XMPPEventKind: Equatable {
    case started
    case stopped
    case error(XMPPError)
    case disconnected(XMPPError?)
    case certificateChallenge(CertificateChallenge)
    case tlsConnected
    case saslSucceeded
    case saslFailed(XMPPError)
    case bound
    case sessionReady(resumed: Bool)
    case mamInitialReady
    case initialSyncComplete
    case rosterChanged(RosterSnapshot)
    case presenceChanged(PresenceRosterSnapshot)
    case subscriptionRequest(BareJID)
    case subscriptionApproved(BareJID)
    case subscriptionRemoved(BareJID)
    case nickChanged(NickSnapshot)
    case avatarChanged(jid: BareJID, avatar: AvatarSnapshot?)
    case avatarHTTPRequest(XMPPAvatarHTTPRequest)
    case vCardChanged(jid: BareJID, vCard: VCardSnapshot?)
    case bookmarksChanged([BookmarkSnapshot])
    case blockingChanged
    case softwareVersionResult(SoftwareVersionResult)
    case messageHistoryCleared
    case chatsChanged(ChatSnapshot)
    case messageChanged(MessageChange)
    case messagePageLoaded(MessagePage)
    case messageDetailLoaded(MessageDetail)
    case messageChatState(dialogJID: BareJID, state: MessageChatState)
    case messageSyncStarted(MessageSync)
    case messageSyncFinished(MessageSync)
    case messageSyncFailed(sync: MessageSync?, error: XMPPError)
    case httpUploadSlot(HTTPUploadSlot)
    case call(XMPPCallEvent)
    case callHistoryChanged
    case omemoSelfReady
    case omemoIdentityChanged(OMEMOIdentityChange)
    case omemoIdentitiesChanged(jid: BareJID, identities: [OMEMOIdentitySnapshot])
    case omemoDialogChanged(OMEMODialogSnapshot)
    case omemoDialogsInvalidated
    case omemoSyncStarted(OMEMOSync)
    case omemoSyncFinished(OMEMOSync)
    case omemoSyncFailed(sync: OMEMOSync?, error: XMPPError)
    case registrationFlows([RegistrationFlow])
    case registrationChallenge(RegistrationChallenge)
    case registrationSucceeded(RegistrationSuccess)
    case registrationFailed(XMPPError)
    case actionResult(XMPPActionResult)
    case lifecycleChanged(XMPPConnectionState)
    case ignored(type: UInt32)
}

struct XMPPEvent: Equatable {
    let clientID: XMPPClientID
    let account: BareJID?
    let sequence: UInt64
    let kind: XMPPEventKind

    init(clientID: XMPPClientID, account: BareJID? = nil, sequence: UInt64, kind: XMPPEventKind) {
        self.clientID = clientID
        self.account = account
        self.sequence = sequence
        self.kind = kind
    }
}
