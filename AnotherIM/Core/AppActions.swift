import another_logger_swift
import another_xmpp_swift
import Collections
import Foundation

enum AppAction {
    enum RegistrationAction {
        case validate(field: RegistrationScreen.Field, value: String)
        case validatePassword(password: String, confirmation: String)
        case setError(field: RegistrationScreen.Field, error: String?)
        case submit(form: Registration)
        case setCaptcha(imageUrl: URL)
        case reloadCaptcha
        case validateCaptcha(code: String)
        case registrationFailed(error: String)
        case registrationDone(jid: String)
    }

    enum LoginAction {
        case tryLogin(jid: String, pass: String)
        case prepareAccount(jid: String, pass: String)
        case accountPrepared(Account)
        case loginDone
        case loginFailed(jid: String)
        case resetStep
    }

    enum AccountsAction {
        case loadFromStorage
        case loadedFromStorage([Account])
        case changeAvailability(jid: String, isActive: Bool)
        case reconnectAll
        case disconnectAll
    }

    enum ClientsAction {
        case attachClient(bareJid: String)
        case clientAttached(bareJid: String)
        case detachClient(bareJid: String)
        case clientDetached(bareJid: String)
        case clientSend(bareJid: String, action: ClientAction)
        case clientEventReceived(bareJid: String, event: ClientEvent)
    }

    enum RosterAction {
        case fetchStored(for: String)
        case fetchedStored(for: String, items: [another_xmpp_swift.RosterItem])
        case addContact(owner: String, jid: String)
        case removeContact(owner: String, jid: String)
        case rosterChangingDone(owner: String)
        case rosterChangingError(owner: String)
        case resetStep
    }

    enum ConversationsListAction {
        case fetch
        case fetched([another_xmpp_swift.Conversation])
        case openConversation(id: String)
        case makeAndOpenConversation(with: String)
        case makeAndOpenGroupConversation(with: String)
        case ensureGroupConversation(roomJid: String)
        case conversationCreated(another_xmpp_swift.Conversation)
    }

    enum ConversationAction: Equatable {
        enum ConversationFetchPurpose: Equatable {
            case initial
            case older
            case newer
            case adHocBackward
            case adHocForward
        }

        enum ConversationRequestOutcome: Equatable {
            case failed(reason: String?)
            case invalidated
        }

        struct ConversationRequestToken: Equatable {
            let windowGeneration: UInt64
            let requestSequence: UInt64
            let purpose: ConversationFetchPurpose
        }

        case open(dialogId: String, ownerBareJid: String)
        case close
        case loadInitial
        case loadOlder
        case sendText(String)
        case commitWindow(ConversationState.ConversationPageCommit)
        case participantStateUpdated(ParticipantState)
    }

    enum MUCAction {
        case createRoom(roomJid: String, ownerJid: String, ownerNickname: String, invitedJids: [String], inviteReason: String?, roomPassword: String?)
        case roomCreatedAndConfigured(roomJid: String)
        case createRoomFailed(reason: String)
        case createFlowResolvedAsExistingRoom(roomJid: String, ownerJid: String)
        case roomCreatedAndLockedForConfig(roomJid: String)
        case applyDefaultRoomConfig(roomJid: String)
        case requestRoomConfig(roomJid: String)
        case roomConfigFetched(roomJid: String, payload: MUCRoomConfigPayload)
        case submitRoomConfig(roomJid: String, payload: MUCRoomConfigPayload)
        case cancelRoomConfig(roomJid: String)
        case sendInvite(roomJid: String, fromJid: String, toJid: String, reason: String?, password: String?)
        case inviteSendSucceeded(roomJid: String, fromJid: String, toJid: String)
        case inviteSendFailed(roomJid: String, fromJid: String, toJid: String, reason: String)
        case inviteReceived(invitation: MUCInvitation)
        case declineInvite(invitation: MUCInvitation, reason: String?)
        case acceptInvite(invitation: MUCInvitation, nick: String)
        case roomJoined(roomJid: String, toJid: String, nick: String)
        case roomJoinFailed(roomJid: String, toJid: String, reason: String)
        case leaveRoom(roomJid: String, reason: String?)
        case roomLeft(roomJid: String, jid: String, leaveReason: MUCLeaveReason)
        case roomLeaveFailed(roomJid: String, jid: String, reason: String)
        case destroyRoom(roomJid: String, reason: String?)
        case roomDestroyed(roomJid: String, jid: String, reason: String?)
        case roomDestroyFailed(roomJid: String, jid: String, reason: String)
    }

    enum Keys {
        case getKeysInfo(jid: String)
        case gotKeysInfo(info: [KeyInfo])
        case setKeyTrust(KeyInfo)
        case clear
    }

    enum CallAction {
        enum Outgoing {
            case start(String, Call.Media, String?, String)
            case preparing(Call)
            case prepared(Call)
            case reported(UUID)
            case sendPropose
            case prepareOffer
            case sendOffer(CallSessionIdentity, String)
            case gotAnswer(String)
            case ready(CallSessionIdentity)
            case reportFailed(UUID, String)
        }

        enum Incoming {
            case start(from: String, media: Call.Media, callId: UUID, sid: String, ownerBareJid: String)
            case reported(UUID)
            case sendRinging
            case remoteFinish(reason: String)
            case sendBusy
            case sendReject
            case sendDecline
            case answered(UUID)
            case sendAnswer(CallSessionIdentity, String)
            case reportFailed(UUID, String)
        }

        enum Ice {
            case sendLocalCandidate(CallSessionIdentity, String, String?, Int32)
            case gotRemoteIce(String, String?, Int32)
        }

        enum Wrappers {
            case initWebRtc
            case initSystem
            case audioEngineReady
            case audioSession(enabled: Bool)
        }

        enum Video {
            case localVideoAvailabilityChanged(CallSessionIdentity, Bool)
            case remoteVideoAvailabilityChanged(CallSessionIdentity, Bool)
            case attachLocalRenderer
            case attachRemoteRenderer
        }

        enum Control {
            case mute
            case unmute
            case audioEnabled(CallSessionIdentity, Bool)
            case switchCamera
            case cameraPositionChanged(CallSessionIdentity, Call.VideoRoute)
            case switchSpeaker
            case speakerChanged(CallSessionIdentity, Bool)
            case enableVideo
            case disableVideo
            case videoChanged(CallSessionIdentity, Bool)
            case endCall
        }

        enum Finishing {
            case endPressed
            case callKitEndRequested(UUID)
            case callKitEnded(UUID)
            case jingleEnded(reason: String)
            case webRtcConnectionBroken(CallSessionIdentity)
            case callKitEndRequestFailed(UUID, String)
            case callKitProviderReset
            case callKitActionTimedOut(UUID)
            case permissionDenied(CallSessionIdentity)
        }

        case wrappers(Wrappers)
        case outgoing(Outgoing)
        case incoming(Incoming)
        case ice(Ice)
        case video(Video)
        case control(Control)
        case finishing(Finishing)
        case clean
        case empty
    }

    enum PushAction: Equatable {
        case bootstrap
        case requestAuthorization
        case authorizationResult(granted: Bool)
        case authorizationFailed(String)
        case registerForRemoteNotifications
        case apnsTokenReceived(String)
        case apnsRegistrationFailed(String)
        case syncRegistrations
        case remoteNotificationReceived(RemotePushPayload)
        case notificationTapped(RemotePushPayload)
    }

    case accounts(AccountsAction)
    case clients(ClientsAction)
    case roster(RosterAction)
    case registration(RegistrationAction)
    case login(LoginAction)
    case conversationsList(ConversationsListAction)
    case conversation(ConversationAction)
    case keys(Keys)
    case muc(MUCAction)
    case call(CallAction)
    case push(PushAction)
}

extension AppAction {
    var logPair: (key: String, payload: [String: String]) {
        another_logger_swift.walkEnum(self)
    }
}
