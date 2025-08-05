import another_xmpp_swift
import Foundation
import Observation

// MARK: - AppState (global)
struct AppState: Equatable, Sendable {
    var accounts: AccountsState = .init()
    var addAccount: AddAccountState = .init()
    var roster: RosterState = .init()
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
    var accountsAvailability: Availability = .noAccounts
}

struct AddAccountState: Equatable, Sendable {
    enum Step: Equatable {
        case inProgress
        case done
        case failure
    }

    var jidStr: String = ""
    var step: Step = .done
}

// MARK: - Roster
struct RosterState: Equatable, Sendable {
    enum ChangingStep: Equatable {
        case idle
        case inProgress
        case done
        case failure
    }

    var items: [another_xmpp_swift.RosterItem] = []
    var changeStep: ChangingStep = .idle
}
