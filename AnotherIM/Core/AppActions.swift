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
        /// Helper so we can add a placeholder without opening conversation
        case ensureGroupConversation(roomJid: String)
        /// Keeping invite/create flow intact
        case conversationCreated(another_xmpp_swift.Conversation)
    }

    enum ConversationAction {
        case getMessages(dialogId: String, anchor: MessageAnchor?, anchorType: MessageAnchorType)
        case messagesFetched(dialogId: String, messages: OrderedSet<Message>, anchorType: MessageAnchorType)
        case messagesUpdated(dialog: String, messages: OrderedSet<Message>)

        case sendText(String)

        case replyToMessage(message: Message)
        case clearReplyTarget
        case deleteMessage(dialogId: String, messageId: String)

        case sendAttachment(FileContainerWrapper)
        case attachmentDownloaded(dialogId: String, messageId: String, wrapper: FileContainerWrapper)
        case attachmentFailed(dialogId: String, error: AttachmentError)
        case clearAttachmentError

        case clearCurrent

        case loadAttachment(dialogId: String, messageId: String, uuid: String)
        case attachmentLoaded(dialogId: String, messageId: String, wrapper: FileContainerWrapper)
    }

    enum MUCAction {
        case createRoom(
            roomJid: String,
            ownerJid: String,
            ownerNickname: String,
            invitedJids: [String],
            inviteReason: String?,
            roomPassword: String?
        )
        case roomCreatedAndConfigured(roomJid: String)
        case createRoomFailed(reason: String)
        case createFlowResolvedAsExistingRoom(roomJid: String, ownerJid: String)
        case roomCreatedAndLockedForConfig(roomJid: String)
        case applyDefaultRoomConfig(roomJid: String)
        case requestRoomConfig(roomJid: String)
        case roomConfigFetched(roomJid: String, payload: MUCRoomConfigPayload)
        case submitRoomConfig(roomJid: String, payload: MUCRoomConfigPayload)
        case cancelRoomConfig(roomJid: String)

        case sendInvite(
            roomJid: String,
            fromJid: String,
            toJid: String,
            reason: String?,
            password: String?
        )
        case inviteSendSucceeded(
            roomJid: String,
            fromJid: String,
            toJid: String
        )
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
            case start(String, Call.Media, String?, String) // jid, media, name, ownerBareJid
            case prepared(Call)
            case reported(UUID)
            case sendPropose
            case prepareOffer
            case sendOffer(String)
            case gotAnswer(String)
            case ready
        }

        enum Incoming {
            case start(String, Call.Media, UUID, String) // fromJid, media, callId, ownerBareJid
            case sendRinging
            case remoteFinish(reason: String)
            case sendBusy
            case answered
            case sendAnswer(String)
        }

        enum Ice {
            case sendLocalCandidate(String, String?, Int32)
            case gotRemoteIce(String, String?, Int32)
        }

        enum Wrappers {
            case initWebRtc
            case initSystem
            case audioEngineReady
            case audioSession(enabled: Bool)
        }

        enum Video {
            case localVideoReady
            case remoteVideoReady
            case attachLocalRenderer
            case attachRemoteRenderer
        }

        enum Control {
            case mute
            case unmute
            case audioEnabled(Bool)

            case switchCamera
            case cameraPositionChanged(Call.VideoRoute)

            case switchSpeaker
            case speakerChanged(enabled: Bool)

            case enableVideo
            case disableVideo
            case videoChanged(enabled: Bool)

            case endCall
        }

        enum Finishing {
            case endPressed
            case callKitEnded
            case jingleEnded(reason: String)
        }

        case wrappers(Wrappers)
        case outgoing(Outgoing)
        case incoming(Incoming)
        case ice(Ice)
        case video(Video)
        case control(Control)
        case finishing(Finishing)

        case clean
        case empty // in case when we don't need process wrappers events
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
}

extension AppAction {
    var logPair: (key: String, payload: [String: String]) {
        another_logger_swift.walkEnum(self)
    }
}
