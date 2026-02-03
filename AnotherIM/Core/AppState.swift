import another_xmpp_swift
import Collections
import Foundation
import Observation

// MARK: - AppState (global)
struct AppState: Equatable, Sendable {
    var accounts: AccountsState = .init()
    var roster: RosterState = .init()
    var registration: RegistrationState = .init()
    var login: LoginState = .init()
    var conversationsList: ConversationsListState = .init()
    var conversation: ConversationState = .init()
    var keys: KeysState = .init()
    var createMUC: CreateMUCState = .init()
    var mucInvites: MUCInvitesOutgoingState = .init()
    var mucIncomingInvites: MUCIncomingInvitesState = .init()
    var mucRoomLeave: MUCRoomLeaveState = .init()
    var mucRoomDestroy: MUCRoomDestroyState = .init()
    var mucRoomConfigPayloadByRoomJid: [String: MUCRoomConfigPayload] = [:]
    var receivedMucInvites: [MUCInvitation] = []
    var call: CallState = .init()
}

// MARK: - Login
struct LoginState: Equatable, Sendable {
    enum Step: Equatable {
        case inProgress
        case done
        case failure
    }

    var step: Step = .done
    var preparedAccount: Account?
    var maxAttachmentSizeBytes: Int = 0
}

// MARK: - Registration
struct RegistrationState: Equatable, Sendable {
    enum Step: Equatable {
        case idle
        case inProgress
        case captchaRequired(imageUrl: URL?)
        case error(field: RegistrationScreen.Field, message: String?)
        case failure(message: String)
        case done
    }

    var availableServers: [Server] = [
        .init(serverId: "1", name: "another.im"),
        .init(serverId: "2", name: "conversations.im")
    ]
    var registrationStep: Step = .idle
    var preparedAccount: Account?
}

// MARK: - Accounts
struct AccountsState: Equatable, Sendable {
    enum Availability {
        case noAccounts
        case allDisabled
        case someEnabled
        case fetching
    }

    var list: [Account] = []
    var accountsAvailability: Availability = .fetching
}

// MARK: - Roster
struct RosterState: Equatable, Sendable {
    enum ChangingStep: Equatable {
        case idle
        case inProgress
        case done
        case failure
    }

    var items: [String: [another_xmpp_swift.RosterItem]] = [:]
    var changeStep: ChangingStep = .idle
}

// MARK: - Chats
struct ConversationsListState: Equatable, Sendable {
    var list: [another_xmpp_swift.Conversation] = []
}

struct ConversationState: Equatable, Sendable {
    enum LoadingState {
        case idle
        case loadingInitial
        case loadingHistory
        case sending
        case loaded
        case empty
    }

    var current: another_xmpp_swift.Conversation?
    var messages: OrderedSet<Message> = .init()
    var loadingState: LoadingState = .idle
    var attachmentError: AttachmentError?

    var attachments: [String: FileContainer] = [:]
}

struct KeysState: Equatable, Sendable {
    var bareJid: String = ""
    var keys: [KeyInfo] = []
}

// MARK: - Multi-User Chats
struct CreateMUCState: Equatable, Sendable {
    enum State: Equatable {
        case idle
        case creatingRoom
        case configuringRoom
        case sendingInvites
        case done
        case failed(reason: String)
    }
    
    struct RoomConfig: Equatable, Sendable {
        let ownerJid: String
        let ownerNickname: String
        let roomName: String
        let invitedJids: [String]
        let inviteReason: String?
        let roomPassword: String?
        var roomJid: String?
    }
    
    var loadingState: State = .idle
    var roomConfig: RoomConfig?
}

// MARK: - MUC outgoing invites state
struct MUCInvitesOutgoingState: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let roomJid: String
        let fromJid: String // we will need this field because of multiple accounts
        let toJid: String
    }

    struct Failure: Equatable, Sendable {
        let roomJid: String
        let toJid: String
        let fromJid: String
        let reason: String
    }

    enum Status: Equatable, Sendable {
        case idle
        case sending
        case sent
        case failed(reason: String)
    }

    var statusByKey: [Key: Status] = [:]

    var failures: [Failure] = []
}

// MARK: - MUC incoming invites state
struct MUCIncomingInvitesState: Equatable, Sendable {
    enum InviteKind: Int, Hashable, Sendable, Equatable {
        case mediated = 0
        case direct = 1

        init(_ kind: MUCInvitation.Kind) {
            switch kind {
            case .mediated:
                self = .mediated
                
            case .direct:
                self = .direct
            }
        }
    }

    struct Key: Hashable, Sendable {
        let roomJid: String
        let fromJid: String
        let toJid: String
        let kind: InviteKind

        init(invitation: MUCInvitation) {
            roomJid = invitation.roomJid
            fromJid = invitation.from
            toJid = invitation.to
            kind = InviteKind(invitation.kind)
        }
    }

    enum Status: Equatable, Sendable {
        case idle
        case accepting
        case failed(reason: String)
    }

    var statusByKey: [Key: Status] = [:]
}

// MARK: - MUC room leave state
struct MUCRoomLeaveState: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let roomJid: String
        let jid: String
    }
    
    enum Status: Equatable, Sendable {
        case leaving
        case failed(reason: String)
    }
    
    var statusByKey: [Key: Status] = [:]
}

// MARK: - MUC room destroy state
struct MUCRoomDestroyState: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let roomJid: String
        let jid: String
    }
    
    enum Status: Equatable, Sendable {
        case destroying
        case failed(reason: String)
    }
    
    var statusByKey: [Key: Status] = [:]
struct CallState: Equatable, Sendable {
    enum Status {
        case connecting
        case active
    }

    var praticipantJid: String = ""
    var status: Status = .connecting
}
