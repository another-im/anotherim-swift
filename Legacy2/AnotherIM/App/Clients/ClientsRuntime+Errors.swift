import another_xmpp

enum ClientsRuntimeError: Error, Equatable {
    case clientAlreadyExists(BareJID)
    case clientNotFound(BareJID)
    case invalidAccountJid(BareJID)
}
