import another_xmpp_swift

enum AppAction: Sendable {
    case accounts(AccountsAction)
    case clients(ClientsAction)
    case roster(RosterAction)
}

enum AccountsAction: Sendable {
    enum AddAction: Sendable {
        case addWithLogin(jid: String, pass: String)
        case accountPrepared(Account)
        case addAccountDone(Account)
        case addAccountFailed(String)
        case resetStep
    }

    case loadFromStorage
    case loadedFromStorage([Account])

    // case setEnabled(String)
    // case setDisabled(String)

    case addAction(AddAction)
}

enum ClientsAction {
    case attachClient(bareJid: String)
    case clientAttached(bareJid: String)

    case detachClient(bareJid: String)
    case clientDetached(bareJid: String)

    case clientSend(bareJid: String, action: ClientAction)
    case clientEventReceived(bareJid: String, event: ClientEvent)
}

enum RosterAction: Sendable {
    case fetchFromDb(for: String)
    case fetchedFromDb(for: String, items: [another_xmpp_swift.RosterItem])

    case addContact(owner: String, jid: String)
    case removeContact(owner: String, jid: String)
    case rosterChangingDone(owner: String)
    case rosterChangingError(owner: String)
    case resetStep
}
