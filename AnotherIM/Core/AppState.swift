import another_xmpp_swift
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
    enum PageQuery {
        case idle
        case fetching
    }

    var current: another_xmpp_swift.Conversation?
    var messagesPage: another_xmpp_swift.MessagesPage.Page = .blank
    var pageQueryStatus: PageQuery = .idle
    var lastForwardRequested: another_xmpp_swift.MessagesPage.Key?
    var lastBackwardRequested: another_xmpp_swift.MessagesPage.Key?
    var lastVisibleMinMessageKey: another_xmpp_swift.MessagesPage.Key?
    var lastVisibleMaxMessageKey: another_xmpp_swift.MessagesPage.Key?
}
