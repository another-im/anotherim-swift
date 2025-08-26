import another_logger_swift
import another_xmpp_swift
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
        case registrationDone
    }

    enum AccountsAction {
        enum AddAction {
            case addWithLogin(jid: String, pass: String)
            case accountPrepared(Account)
            case addAccountDone(Account)
            case addAccountFailed(String)
            case resetStep
        }

        case loadFromStorage
        case loadedFromStorage([Account])
        case addAction(AddAction)

        // case setEnabled(String)
        // case setDisabled(String)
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

    enum ConversationsAction {
        case fetch
        case fetched([another_xmpp_swift.Conversation])
    }

    case accounts(AccountsAction)
    case clients(ClientsAction)
    case roster(RosterAction)
    case registration(RegistrationAction)
    case conversations(ConversationsAction)
}

extension AppAction {
    var logPair: (key: String, payload: [String: String]) {
        another_logger_swift.walkEnum(self)
    }
}
