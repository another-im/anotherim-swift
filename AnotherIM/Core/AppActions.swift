import another_xmpp_swift
import Foundation

protocol ActionLogKey: Sendable {
    var logString: (key: String, payload: String) { get }
}

enum AppAction: ActionLogKey {
    enum RegistrationAction: ActionLogKey {
        case validate(field: RegistrationScreen.Field, value: String)
        case validatePassword(password: String, confirmation: String)
        case setError(field: RegistrationScreen.Field, error: String?)
        case submit(form: Registration)
        case setCaptcha(imageUrl: URL)
        case reloadCaptcha
        case validateCaptcha(code: String)
        case registrationDone

        var logString: (key: String, payload: String) {
            switch self {
            case .validate(let field, let value): ("validate", "field: \(field), value: \(value)")
            case .validatePassword(let password, let confirmation): ("validatePassword", "password: \(password), confirmation: \(confirmation)")
            case .setError(let field, let error): ("setError", "field: \(field), error: \(error ?? "nil")")
            case .submit: ("submit", "")
            case .setCaptcha(let imageUrl): ("setCaptcha", "imageUrl: \(imageUrl)")
            case .reloadCaptcha: ("reloadCaptcha", "")
            case .validateCaptcha(let code): ("validateCaptcha", "code: \(code)")
            case .registrationDone: ("registrationDone", "")
            }
        }
    }

    enum AccountsAction: ActionLogKey {
        enum AddAction: ActionLogKey {
            case addWithLogin(jid: String, pass: String)
            case accountPrepared(Account)
            case addAccountDone(Account)
            case addAccountFailed(String)
            case resetStep

            var logString: (key: String, payload: String) {
                switch self {
                case .addWithLogin(let jid, let pass): ("addWithLogin", "jid: \(jid), pass: \(pass)")
                case .accountPrepared(let account): ("accountPrepared", "account: \(account.bareJidStr)")
                case .addAccountDone(let account): ("addAccountDone", "account: \(account.bareJidStr)")
                case .addAccountFailed(let error): ("addAccountFailed", "error: \(error)")
                case .resetStep: ("resetStep", "")
                }
            }
        }

        case loadFromStorage
        case loadedFromStorage([Account])

        // case setEnabled(String)
        // case setDisabled(String)

        case addAction(AddAction)

        var logString: (key: String, payload: String) {
            switch self {
            case .loadFromStorage: ("loadFromStorage", "")
            case .loadedFromStorage(let accounts): ("loadedFromStorage", "count: \(accounts.count)")
            case .addAction(let action): ("addAction.\(action.logString.key)", action.logString.payload)
            }
        }
    }

    enum ClientsAction: ActionLogKey {
        case attachClient(bareJid: String)
        case clientAttached(bareJid: String)

        case detachClient(bareJid: String)
        case clientDetached(bareJid: String)

        case clientSend(bareJid: String, action: ClientAction)
        case clientEventReceived(bareJid: String, event: ClientEvent)

        var logString: (key: String, payload: String) {
            switch self {
            case .attachClient(let bareJid): ("attachClient", "bareJid: \(bareJid)")
            case .clientAttached(let bareJid): ("clientAttached", "bareJid: \(bareJid)")
            case .detachClient(let bareJid): ("detachClient", "bareJid: \(bareJid)")
            case .clientDetached(let bareJid): ("clientDetached", "bareJid: \(bareJid)")
            case .clientSend(let bareJid, let action): ("clientSend", "bareJid: \(bareJid), action: \(action)")
            case .clientEventReceived(let bareJid, let event): ("clientEventReceived", "bareJid: \(bareJid), event: \(event)")
            }
        }
    }

    enum RosterAction: ActionLogKey {
        case fetchStored(for: String)
        case fetchedStored(for: String, items: [another_xmpp_swift.RosterItem])

        case addContact(owner: String, jid: String)
        case removeContact(owner: String, jid: String)
        case rosterChangingDone(owner: String)
        case rosterChangingError(owner: String)
        case resetStep

        var logString: (key: String, payload: String) {
            switch self {
            case .fetchStored(let owner): ("fetchStored", "owner: \(owner)")
            case .fetchedStored(let owner, let items): ("fetchedStored", "owner: \(owner), count: \(items.count)")
            case .addContact(let owner, let jid): ("addContact", "owner: \(owner), jid: \(jid)")
            case .removeContact(let owner, let jid): ("removeContact", "owner: \(owner), jid: \(jid)")
            case .rosterChangingDone(let owner): ("rosterChangingDone", "owner: \(owner)")
            case .rosterChangingError(let owner): ("rosterChangingError", "owner: \(owner)")
            case .resetStep: ("resetStep", "")
            }
        }
    }

    enum ChatsAction: ActionLogKey {
        case fetch
        case fetched([another_xmpp_swift.Message])

        var logString: (key: String, payload: String) {
            switch self {
            case .fetch: ("fetch", "")
            case .fetched(let messages): ("fetched", "count: \(messages.count)")
            }
        }
    }

    case accounts(AccountsAction)
    case clients(ClientsAction)
    case roster(RosterAction)
    case registration(RegistrationAction)

    var logString: (key: String, payload: String) {
        switch self {
        case .accounts(let action): ("accounts.\(action.logString.key)", action.logString.payload)
        case .clients(let action): ("clients.\(action.logString.key)", action.logString.payload)
        case .roster(let action): ("roster.\(action.logString.key)", action.logString.payload)
        case .registration(let action): ("registration.\(action.logString.key)", "\(action.logString.payload)")
        }
    }
}
