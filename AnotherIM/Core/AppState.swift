import another_xmpp_swift
import Foundation
import Observation

// MARK: - AppState (global)
struct AppState: Equatable, Sendable {
    var accounts: AccountsState = .init()
    var roster: RosterState = .init()
    var registration: RegistrationState = .init()
    var conversations: ConversationsState = .init()
}

// MARK: - Registration
struct RegistrationState: Equatable, Sendable {
    enum Step: Equatable {
        case idle
        case inProgress
        case captchaRequired(imageUrl: URL?)
        case error(field: RegistrationScreen.Field, message: String?)
        case done
    }

    var availableServers: [Server] = [.init(serverId: "1", name: "conversations.im")]
    var registrationStep: Step = .idle
}

// MARK: - Accounts
struct AccountsState: Equatable, Sendable {
    enum Availability {
        case noAccounts
        case allDisabled
        case someEnabled
        case fetching
    }

    enum AddStep: Equatable {
        case inProgress
        case done
        case failure
    }

    var list: [Account] = []
    var accountsAvailability: Availability = .fetching
    var selectedAccount: Int = 0

    var addAccountStep: AddStep = .done
    var addAccountPrepared: Account?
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
struct ConversationsState: Equatable, Sendable {
    var list: [another_xmpp_swift.Conversation] = []
}
