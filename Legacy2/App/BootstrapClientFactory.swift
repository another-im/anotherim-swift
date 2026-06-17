import another_logger_swift
import another_xmpp

struct BootstrapClientFactory {
    let userAgent: UserAgent
    let logger: LogSink

    func makeLoginClient(bareJid: BareJID, password: String) throws -> XMPPClientProto {
        try makeClient(bareJid: bareJid, password: password, mode: .authenticate)
    }

    func makeRegistrationClient(bareJid: BareJID, password: String) throws -> XMPPClientProto {
        try makeClient(bareJid: bareJid, password: password, mode: .register)
    }
}

private extension BootstrapClientFactory {
    enum Mode {
        case authenticate
        case register
    }

    func makeClient(bareJid: BareJID, password: String, mode: Mode) throws -> XMPPClientProto {
        guard let localpart = bareJid.localpart else {
            throw AuthFlowFailure.invalidAccountJid
        }
        let credentials = ClientCredentials(
            username: localpart.rawValue,
            password: password
        )

        let bootstrapMode: another_xmpp.BootstrapMode = switch mode {
        case .authenticate:
            .authenticate(credentials)

        case .register:
            .register(
                RegistrationRequest(
                    username: localpart.rawValue,
                    password: password
                )
            )
        }

        let config = XMPPClientConfig(
            userAgent: userAgent,
            storageType: .inMemory,
            bootstrapMode: bootstrapMode,
            logger: logger.scoped("xmpp-bootstrap", nil)
        )

        return try makeXmppClient(
            jid: bareJid.rawValue,
            config: config
        )
    }
}
