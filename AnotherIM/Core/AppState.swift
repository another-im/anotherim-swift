import another_xmpp_swift
import Foundation
import Observation

// MARK: - AppState (global)
struct AppState: Equatable, Sendable {
    var accounts: AccountsState = .init()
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

    enum AddStep: Equatable {
        case inProgress
        case done
        case failure
    }

    var list: [Account] = []
    var accountsAvailability: Availability = .fetching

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
