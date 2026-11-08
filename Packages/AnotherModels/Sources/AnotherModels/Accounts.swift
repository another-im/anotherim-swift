import Foundation

/// One account's page in the settings: what the backend keeps for it.
public struct AccountDetails: Equatable, Sendable {
    public var account: Account
    public var enabled: Bool
    /// The status message sent with the presence; works offline.
    public var status: String
    /// "" connects over TCP.
    public var websocketURL: String

    /// Profile, password change and deletion need the session up.
    public var isOnline: Bool {
        switch account.connection {
        case .online, .synchronizing: enabled
        default: false
        }
    }

    public init(account: Account, enabled: Bool, status: String, websocketURL: String) {
        (self.account, self.enabled, self.status, self.websocketURL) = (account, enabled, status, websocketURL)
    }
}

/// What the account's server says of itself.
/// A gateway the account's domain offers (XEP-0100): Telegram, Matrix, SMS…,
/// and whether the account is linked to it.
public struct Gateway: Identifiable, Hashable, Sendable {
    public var id: String { jid }
    public var jid: String
    public var name: String
    /// The disco identity's type: `telegram`, `matrix`, `sms`, …
    public var network: String
    public var linked: Bool

    public init(jid: String, name: String, network: String, linked: Bool) {
        (self.jid, self.name, self.network, self.linked) = (jid, name, network, linked)
    }
}

/// One element of the account's stream as the XML console saw it, credentials redacted.
public struct ConsoleLine: Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// Ours going out, else the server's coming in.
    public var outgoing: Bool
    public var date: Date
    public var xml: String

    public init(outgoing: Bool, date: Date, xml: String) { (self.outgoing, self.date, self.xml) = (outgoing, date, xml) }
}

/// What linking to a gateway asks (XEP-0077): its words and form, or that it is done.
public struct GatewayStep: Equatable, Sendable {
    public var linked: Bool
    public var instructions: String
    public var form: DataForm?
    /// The service's refusal of the last answer, "" for none.
    public var error: String

    public init(linked: Bool, instructions: String = "", form: DataForm? = nil, error: String = "") {
        (self.linked, self.instructions, self.form, self.error) = (linked, instructions, form, error)
    }
}

/// What our vCard says of us (XEP-0292 with its vcard-temp copy), and who
/// may read it. "" or [] for what it does not say.
public struct Profile: Equatable, Sendable {
    public var fullName = ""
    public var pronouns = ""
    public var about = ""
    public var emails: [String] = []
    public var phones: [String] = []
    public var website = ""
    public var organization = ""
    public var title = ""
    public var locality = ""
    public var country = ""
    /// YYYY-MM-DD, or --MM-DD without the year.
    public var birthday = ""
    /// Who sees it (`vcard visibility`, modern XMPP's three levels).
    public var visibility = Visibility.contacts
    /// Anyone may read all of it.
    public var everyone: Bool { visibility == .everyone }

    public enum Visibility: String, CaseIterable, Hashable, Sendable {
        /// All of it for contacts only.
        case contacts
        /// The picture and the nickname for anyone, the rest for contacts.
        case basic
        /// All of it for anyone.
        case everyone = "public"
    }

    public init() {}
}

/// One client of the account as the server lists it (XEP-0494), or one of
/// our online resources where the server lists none.
public struct AccountSession: Identifiable, Hashable, Sendable {
    public var id: String
    /// Its software and device, or the resource.
    public var name: String
    public var connected: Bool
    public var lastSeen: Date?
    /// Where it last came from, when the server keeps addresses.
    public var address: String

    public init(id: String, name: String, connected: Bool, lastSeen: Date? = nil, address: String = "") {
        (self.id, self.name, self.connected, self.lastSeen, self.address) = (id, name, connected, lastSeen, address)
    }
}

public struct ServerInfo: Equatable, Sendable {
    public enum Push: Sendable { case supported, unsupported, unknown }

    public struct Identity: Hashable, Sendable {
        public var category: String
        public var type: String
        public var name: String

        public init(category: String, type: String, name: String) {
            (self.category, self.type, self.name) = (category, type, name)
        }
    }

    public var domain: String
    public var software: String
    public var version: String
    public var os: String
    /// The WebSocket URL, or host:port; "" when the server's own.
    public var endpoint: String
    public var push: Push
    public var identities: [Identity]
    /// Feature namespaces (XEP-0030).
    public var features: [String]
    /// The connection as negotiated: pairs of what and how, in order ("TLS", "1.3 · TLS_AES_128_GCM_SHA256").
    public var connection: [Fact] = []

    public struct Fact: Hashable, Sendable {
        /// What it is: `transport`, `tls`, `sasl`, `sm`, `csi`, `fast`, `bind2`, `since`.
        public var key: String
        public var value: String

        public init(_ key: String, _ value: String) { (self.key, self.value) = (key, value) }
    }

    public init(domain: String, software: String = "", version: String = "", os: String = "", endpoint: String = "", push: Push = .unknown, identities: [Identity] = [], features: [String] = []) {
        (self.domain, self.software, self.version, self.os, self.endpoint, self.push, self.identities, self.features) =
            (domain, software, version, os, endpoint, push, identities, features)
    }

    /// The XEP a feature namespace comes from, for the ones worth naming.
    public static func xep(for feature: String) -> (number: String, title: String)? {
        knownFeatures[feature]
    }

    private static let knownFeatures: [String: (number: String, title: String)] = [
        "http://jabber.org/protocol/disco#info": ("XEP-0030", "Service Discovery"),
        "http://jabber.org/protocol/pubsub": ("XEP-0060", "Publish-Subscribe"),
        "jabber:iq:register": ("XEP-0077", "In-Band Registration"),
        "jabber:iq:version": ("XEP-0092", "Software Version"),
        "urn:xmpp:receipts": ("XEP-0184", "Delivery Receipts"),
        "urn:xmpp:blocking": ("XEP-0191", "Blocking Command"),
        "urn:xmpp:sm:3": ("XEP-0198", "Stream Management"),
        "urn:xmpp:ping": ("XEP-0199", "XMPP Ping"),
        "urn:xmpp:time": ("XEP-0202", "Entity Time"),
        "urn:xmpp:carbons:2": ("XEP-0280", "Message Carbons"),
        "urn:xmpp:message-correct:0": ("XEP-0308", "Last Message Correction"),
        "urn:xmpp:mam:2": ("XEP-0313", "Message Archive Management"),
        "urn:xmpp:chat-markers:0": ("XEP-0333", "Chat Markers"),
        "urn:xmpp:csi:0": ("XEP-0352", "Client State Indication"),
        "urn:xmpp:push:0": ("XEP-0357", "Push Notifications"),
        "urn:xmpp:http:upload:0": ("XEP-0363", "HTTP File Upload"),
        "urn:xmpp:bookmarks:1": ("XEP-0402", "PEP Native Bookmarks"),
        "urn:xmpp:message-retract:1": ("XEP-0424", "Message Retraction"),
        "urn:xmpp:fallback:0": ("XEP-0428", "Fallback Indication"),
        "urn:xmpp:reactions:0": ("XEP-0444", "Message Reactions"),
        "urn:xmpp:reply:0": ("XEP-0461", "Message Replies"),
        "urn:xmpp:sasl:2": ("XEP-0388", "Extensible SASL Profile"),
        "urn:xmpp:fast:0": ("XEP-0484", "Fast Authentication Streamlining Tokens")
    ]
}

/// The accounts, as the settings need them. Errors are thrown in the
/// backend's words (`localizedDescription`).
public struct AccountsClient: Sendable {
    /// Every account, sorted by address; `.disabled` connection when off.
    public var list: @MainActor @Sendable () async throws -> [Account]
    /// Ticks whenever an account, its connection or its nickname changes.
    public var changes: @MainActor @Sendable () -> AsyncStream<Void>
    public var setEnabled: @MainActor @Sendable (_ jid: String, _ enabled: Bool) async throws -> Void
    /// Nil when the account is gone.
    public var details: @MainActor @Sendable (_ jid: String) async throws -> AccountDetails?
    public var setNickname: @MainActor @Sendable (_ jid: String, _ nickname: String) async throws -> Void
    public var setStatus: @MainActor @Sendable (_ jid: String, _ status: String) async throws -> Void
    /// "" goes back to TCP; takes effect at the next connect.
    public var setWebsocketURL: @MainActor @Sendable (_ jid: String, _ url: String) async -> Void
    /// `atServer`: changed at the server (XEP-0077) and kept here; else only the copy kept here.
    public var setPassword: @MainActor @Sendable (_ jid: String, _ password: String, _ atServer: Bool) async throws -> Void
    /// The picture's bytes; nil when none.
    public var avatar: @MainActor @Sendable (_ jid: String) -> Data?
    public var publishAvatar: @MainActor @Sendable (_ jid: String, _ data: Data) async throws -> Void
    public var clearAvatar: @MainActor @Sendable (_ jid: String) async throws -> Void
    public var clearHistory: @MainActor @Sendable (_ jid: String) async throws -> Void
    /// The account, its history, files and keys go from this device; it stays on the server.
    public var remove: @MainActor @Sendable (_ jid: String) async throws -> Void
    /// Deleted at the server (XEP-0077), then here.
    public var deleteFromServer: @MainActor @Sendable (_ jid: String) async throws -> Void
    /// The blocked addresses; nil when the server cannot block (XEP-0191).
    public var blocked: @MainActor @Sendable (_ jid: String) async throws -> [String]?
    /// `jids` nil unblocks everyone.
    public var unblock: @MainActor @Sendable (_ jid: String, _ jids: [String]?) async throws -> Void
    public var server: @MainActor @Sendable (_ jid: String) async throws -> ServerInfo
    /// A link another device signs in with (XEP-0484 FAST, `account link_device`),
    /// which also verifies the two devices' OMEMO keys for each other.
    public var linkDevice: @MainActor @Sendable (_ jid: String) async throws -> String
    /// The account's clients (XEP-0494 `clients list`); where the server lists none, its online resources.
    public var sessions: @MainActor @Sendable (_ jid: String) async -> [AccountSession]
    /// Our vCard, and its writing (`vcard set`: vCard4 to PEP and the vcard-temp copy; what it does not name stays).
    public var profile: @MainActor @Sendable (_ jid: String) async throws -> Profile
    public var saveProfile: @MainActor @Sendable (_ jid: String, _ profile: Profile) async throws -> Void
    /// The domain's gateways, and linking the account to one: its form, the answers, and letting go.
    public var gateways: @MainActor @Sendable (_ jid: String) async -> [Gateway]
    public var gatewayStep: @MainActor @Sendable (_ jid: String, _ gateway: String) async throws -> GatewayStep
    public var linkGateway: @MainActor @Sendable (_ jid: String, _ gateway: String, _ answers: [String: [String]]) async throws -> GatewayStep
    public var unlinkGateway: @MainActor @Sendable (_ jid: String, _ gateway: String) async throws -> Void
    /// The account's XML console: on while the stream is followed (what the session kept first), off when it ends.
    public var console: @MainActor @Sendable (_ jid: String) -> AsyncStream<ConsoleLine>

    public init(
        list: @escaping @MainActor @Sendable () async throws -> [Account],
        changes: @escaping @MainActor @Sendable () -> AsyncStream<Void>,
        setEnabled: @escaping @MainActor @Sendable (String, Bool) async throws -> Void,
        details: @escaping @MainActor @Sendable (String) async throws -> AccountDetails?,
        setNickname: @escaping @MainActor @Sendable (String, String) async throws -> Void,
        setStatus: @escaping @MainActor @Sendable (String, String) async throws -> Void,
        setWebsocketURL: @escaping @MainActor @Sendable (String, String) async -> Void,
        setPassword: @escaping @MainActor @Sendable (String, String, Bool) async throws -> Void,
        avatar: @escaping @MainActor @Sendable (String) -> Data?,
        publishAvatar: @escaping @MainActor @Sendable (String, Data) async throws -> Void,
        clearAvatar: @escaping @MainActor @Sendable (String) async throws -> Void,
        clearHistory: @escaping @MainActor @Sendable (String) async throws -> Void,
        remove: @escaping @MainActor @Sendable (String) async throws -> Void,
        deleteFromServer: @escaping @MainActor @Sendable (String) async throws -> Void,
        blocked: @escaping @MainActor @Sendable (String) async throws -> [String]?,
        unblock: @escaping @MainActor @Sendable (String, [String]?) async throws -> Void,
        server: @escaping @MainActor @Sendable (String) async throws -> ServerInfo,
        linkDevice: @escaping @MainActor @Sendable (String) async throws -> String = { _ in "" },
        sessions: @escaping @MainActor @Sendable (String) async -> [AccountSession] = { _ in [] },
        profile: @escaping @MainActor @Sendable (String) async throws -> Profile = { _ in Profile() },
        saveProfile: @escaping @MainActor @Sendable (String, Profile) async throws -> Void = { _, _ in },
        gateways: @escaping @MainActor @Sendable (String) async -> [Gateway] = { _ in [] },
        gatewayStep: @escaping @MainActor @Sendable (String, String) async throws -> GatewayStep = { _, _ in GatewayStep(linked: false) },
        linkGateway: @escaping @MainActor @Sendable (String, String, [String: [String]]) async throws -> GatewayStep = { _, _, _ in GatewayStep(linked: true) },
        unlinkGateway: @escaping @MainActor @Sendable (String, String) async throws -> Void = { _, _ in },
        console: @escaping @MainActor @Sendable (String) -> AsyncStream<ConsoleLine> = { _ in AsyncStream { $0.finish() } }
    ) {
        self.list = list
        self.changes = changes
        self.setEnabled = setEnabled
        self.details = details
        self.setNickname = setNickname
        self.setStatus = setStatus
        self.setWebsocketURL = setWebsocketURL
        self.setPassword = setPassword
        self.avatar = avatar
        self.publishAvatar = publishAvatar
        self.clearAvatar = clearAvatar
        self.clearHistory = clearHistory
        self.remove = remove
        self.deleteFromServer = deleteFromServer
        self.blocked = blocked
        self.unblock = unblock
        self.server = server
        self.linkDevice = linkDevice
        self.sessions = sessions
        self.profile = profile
        self.saveProfile = saveProfile
        self.gateways = gateways
        self.gatewayStep = gatewayStep
        self.linkGateway = linkGateway
        self.unlinkGateway = unlinkGateway
        self.console = console
    }
}
