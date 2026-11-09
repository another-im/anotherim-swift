import Foundation

/// What the sign-in screen offers and in which order, apart from the
/// drawing, as anotherim-js's `state/signin-methods.ts` has it: OAuth first,
/// then the QR code and the restore (a fresh install only), the
/// organisation's broker (only where one is configured), "Sign in with
/// options" (the password, for legacy servers) and the sign-up.
enum SignInMethod: Equatable, Sendable {
    /// The address, then the provider's own page (`OAuthSignIn`).
    case oauth
    /// A code another device of the user's shows (`account add_from_uri`).
    case qrCode
    /// A backup made on another device (`AppEnvironment.restoreBackup`).
    case restore
    /// The organisation's broker (`SsoLogin`).
    case sso
    /// The address and the password over the backend, for a server with no
    /// page of its own: *Use address and password* on the menu.
    case options
    /// XEP-0077 in-band sign-up (`RegistrationViewModel`).
    case register
}

/// Where the sign-in is drawn: the welcome screen's (the first account), or
/// the add-account sheet's, where accounts are there already.
enum SignInContext: Equatable, Sendable {
    case welcome
    case addAccount

    /// The welcome's: Create an account and the restore are the welcome
    /// screen's own buttons, so the menu leaves them out (web's `intro`).
    var intro: Bool { self == .welcome }
    /// The sheet's: the title says "Add an account", and a sign-in code
    /// (for a fresh install) and a restore (into an empty store) are not
    /// offered (web's `closable`).
    var closable: Bool { self == .addAccount }
}

enum SignInMethods {
    /// The provider an address with no server of its own is at.
    static let defaultServer = "another.im"

    struct Input: Equatable, Sendable {
        /// The password way: the options, the sign-up and OAuth with it.
        var password = true
        /// The device-link way: the QR code.
        var modern = true
        /// The broker way.
        var sso = true
        /// Whether a broker is configured (`SsoLogin.isConfigured`).
        var brokerConfigured = false
        /// The restore (`AppEnvironment.restoreBackup`).
        var backup = true
        /// In the add-account sheet.
        var closable = false
    }

    /// The first screen's ways in, in the order drawn: OAuth first.
    static func methods(_ input: Input) -> [SignInMethod] {
        var out: [SignInMethod] = []
        if input.password { out.append(.oauth) }
        if input.modern, !input.closable { out.append(.qrCode) }
        if input.backup, !input.closable { out.append(.restore) }
        if input.sso, input.brokerConfigured { out.append(.sso) }
        if input.password { out += [.options, .register] }
        return out
    }

    /// The ways drawn as buttons under the address, after "or": the QR code
    /// and the broker, and the restore where the welcome has no button of
    /// its own for it (web's `#menu`).
    static func otherWays(_ methods: [SignInMethod], intro: Bool) -> [SignInMethod] {
        methods.filter { $0 == .qrCode || $0 == .sso || ($0 == .restore && !intro) }
    }

    /// A server name: a hostname, no scheme, no path.
    static func validServer(_ server: String) -> Bool {
        let pattern = #"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$"#
        return server.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// What the address field names (web's `addressTarget`).
enum AddressTarget: Equatable, Sendable {
    case account(BareJID)
    /// A server alone: a dot, no @.
    case server(String)
    case none

    /// The address field read against the provider: `ann@example.org` is
    /// that account, `ann` is ann at the provider, `example.org` is a server
    /// alone, and anything else is not yet an address. An account comes back
    /// lowercased, as the server binds it.
    init(_ text: String, provider: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace || $0 == "/" }) else {
            self = .none
            return
        }
        if value.contains("@") {
            guard let jid = try? BareJID(value.lowercased()), jid.localpart != nil, SignInMethods.validServer(jid.domain) else {
                self = .none
                return
            }
            self = .account(jid)
            return
        }
        if value.contains("."), SignInMethods.validServer(value) {
            self = .server(value.lowercased())
            return
        }
        let domain = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard SignInMethods.validServer(domain), let jid = try? BareJID("\(value.lowercased())@\(domain)") else {
            self = .none
            return
        }
        self = .account(jid)
    }

    /// The server the address names, if any.
    var domain: String? {
        switch self {
        case .account(let jid): jid.domain
        case .server(let domain): domain
        case .none: nil
        }
    }
}
