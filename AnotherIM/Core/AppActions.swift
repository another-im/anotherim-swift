import another_xmpp_swift

enum AppAction: Sendable {
    case accounts(AccountsAction)
    case clients(ClientsAction)
    case addAccount(AddAccountAction)
    case roster(RosterAction)
}

enum AccountsAction: Sendable {
    case loadFromStorage
    case loadedFromStorage([Account])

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

enum AddAccountAction: Sendable {
    case addWithLogin(jid: String, pass: String)
    case addAccountDone(String)
    case addAccountFailed(String)
    case resetStep
}

enum RosterAction: Sendable {
    case setRosters([another_xmpp_swift.RosterItem])

    case loadFromStorageFor(bareJid: String)
    case loadedFromStorageFor(bareJid: String, items: [another_xmpp_swift.RosterItem])

    case addContact(owner: String, jid: String)
    case removeContact(owner: String, jid: String)
    case rosterChangingDone
    case rosterChangingError
    case resetStep
}
