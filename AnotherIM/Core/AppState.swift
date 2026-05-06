import another_xmpp_swift
import Collections
import Foundation
import Observation

// MARK: - AppState (global)
struct AppState: Equatable {
    var accounts: AccountsState = .init()
    var roster: RosterState = .init()
    var registration: RegistrationState = .init()
    var login: LoginState = .init()
    var conversationsList: ConversationsListState = .init()
    var conversationState: ConversationState = .init()
    var keys: KeysState = .init()
    var createMUC: CreateMUCState = .init()
    var mucInvites: MUCInvitesOutgoingState = .init()
    var mucIncomingInvites: MUCIncomingInvitesState = .init()
    var mucRoomLeave: MUCRoomLeaveState = .init()
    var mucRoomDestroy: MUCRoomDestroyState = .init()
    var mucRoomConfigPayloadByRoomJid: [String: MUCRoomConfigPayload] = [:]
    var receivedMucInvites: [MUCInvitation] = []
    var callState: CallState = .init()
    var pushState: PushState = .init()
}

// MARK: - Login
struct LoginState: Equatable {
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
struct RegistrationState: Equatable {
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
struct AccountsState: Equatable {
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
struct RosterState: Equatable {
    enum ChangingStep: Equatable {
        case idle
        case inProgress
        case done
        case failure
    }

    var items: [String: [another_xmpp_swift.RosterItem]] = [:]
    var changeStep: ChangingStep = .idle
}

// MARK: - Chats List
struct ConversationsListState: Equatable {
    var list: [another_xmpp_swift.Conversation] = []
}

// MARK: - Chat
struct ConversationState: Equatable {
    struct ConversationPageCommit: Equatable {
        let windowGeneration: UInt64
        let messages: [Message]
        let isInitialLoading: Bool
        let isLoadingOlder: Bool
    }

    var windowGeneration: UInt64 = 0
    var dialogId: String?
    var ownerBareJid: String?
    var messages: [Message] = []
    var isInitialLoading = false
    var isLoadingOlder = false

    var hasActiveDialog: Bool {
        dialogId != nil && ownerBareJid != nil
    }

    var oldestAnchor: MessageAnchor? {
        messages.first?.anchor
    }

    var participantState: ParticipantState = .inactive
}

// MARK: - Keys
struct KeysState: Equatable {
    var bareJid: String = ""
    var keys: [KeyInfo] = []
}

// MARK: - Multi-User Chats
struct CreateMUCState: Equatable {
    enum State: Equatable {
        case idle
        case creatingRoom
        case configuringRoom
        case sendingInvites
        case done
        case failed(reason: String)
    }

    struct RoomConfig: Equatable {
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
struct MUCInvitesOutgoingState: Equatable {
    struct Key: Hashable {
        let roomJid: String
        let fromJid: String // we will need this field because of multiple accounts
        let toJid: String
    }

    struct Failure: Equatable {
        let roomJid: String
        let toJid: String
        let fromJid: String
        let reason: String
    }

    enum Status: Equatable {
        case idle
        case sending
        case sent
        case failed(reason: String)
    }

    var statusByKey: [Key: Status] = [:]

    var failures: [Failure] = []
}

// MARK: - MUC incoming invites state
struct MUCIncomingInvitesState: Equatable {
    enum InviteKind: Int, Hashable, Equatable {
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

    struct Key: Hashable {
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

    enum Status: Equatable {
        case idle
        case accepting
        case failed(reason: String)
    }

    var statusByKey: [Key: Status] = [:]
}

// MARK: - MUC room leave state
struct MUCRoomLeaveState: Equatable {
    struct Key: Hashable {
        let roomJid: String
        let jid: String
    }

    enum Status: Equatable {
        case leaving
        case failed(reason: String)
    }

    var statusByKey: [Key: Status] = [:]
}

// MARK: - MUC room destroy state
struct MUCRoomDestroyState: Equatable {
    struct Key: Hashable {
        let roomJid: String
        let jid: String
    }

    enum Status: Equatable {
        case destroying
        case failed(reason: String)
    }

    var statusByKey: [Key: Status] = [:]
}

// MARK: - Call
struct CallState: Equatable {
    var activeCall: Call?
}

// MARK: - Push
struct PushState: Equatable {
    enum RegistrationStatus: Equatable {
        case supportUpdated(Bool)
        case enabled(serviceJid: String, nodePreview: String)
        case disabled(serviceJid: String, nodePreview: String)
        case failed(
            operation: String,
            serviceJid: String,
            nodePreview: String,
            reason: String?
        )
    }

    var notificationAuthorizationGranted: Bool?
    var remoteNotificationsRegistrationRequested = false
    var regularApnsTokenHex: String?
    var lastAuthorizationError: String?
    var lastRegistrationError: String?
    var registrationStatusByAccount: [String: RegistrationStatus] = [:]
}
