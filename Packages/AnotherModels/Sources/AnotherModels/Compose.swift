import Foundation

/// Someone or a room a picker offers: a chat of the list, or a contact
/// with no chat yet.
public struct Recipient: Identifiable, Hashable, Sendable {
    public var id: ChatID
    public var title: String
    public var isRoom: Bool

    public init(id: ChatID, title: String, isRoom: Bool = false) {
        (self.id, self.title, self.isRoom) = (id, title, isRoom)
    }
}

/// A room a service lists (XEP-0030 disco#items on a MUC service).
public struct ListedRoom: Identifiable, Hashable, Sendable {
    public var id: String { jid }
    public var jid: String
    public var name: String
    public var occupants: Int?

    public init(jid: String, name: String = "", occupants: Int? = nil) {
        (self.jid, self.name, self.occupants) = (jid, name, occupants)
    }
}

/// What a room says of itself before it is joined.
public struct RoomPreview: Hashable, Sendable {
    public var jid: String
    public var name: String
    public var description: String
    public var occupants: Int?
    public var passwordProtected: Bool
    public var membersOnly: Bool
    public var archived: Bool

    public init(
        jid: String, name: String = "", description: String = "", occupants: Int? = nil,
        passwordProtected: Bool = false, membersOnly: Bool = false, archived: Bool = false
    ) {
        (self.jid, self.name, self.description, self.occupants) = (jid, name, description, occupants)
        (self.passwordProtected, self.membersOnly, self.archived) = (passwordProtected, membersOnly, archived)
    }
}

/// Someone asking to see an account's presence (`roster <Subscribe>`).
public struct ContactRequest: Identifiable, Hashable, Sendable {
    public var id: ChatID { ChatID(account: account, jid: jid) }
    public var account: String
    public var jid: String
    /// The nick the request carried; "" when none.
    public var nick: String

    public init(account: String, jid: String, nick: String = "") {
        (self.account, self.jid, self.nick) = (account, jid, nick)
    }
}

/// A group to make.
public struct NewGroup: Hashable, Sendable {
    public enum Kind: Hashable, Sendable, CaseIterable {
        /// Members only, addresses seen by all: OMEMO can be used.
        case privateGroup
        /// Listed and open to anyone, under an address of its own; never encrypted.
        case publicChannel
    }

    public var account: String
    public var kind: Kind
    public var name: String
    public var description: String
    /// A channel's chosen localpart; a private group's is random.
    public var localpart: String?
    public var nick: String
    public var avatar: Data?
    /// OMEMO on from the start; a private group only.
    public var encrypted: Bool
    public var members: [String]

    public init(
        account: String, kind: Kind = .privateGroup, name: String, description: String = "", localpart: String? = nil,
        nick: String, avatar: Data? = nil, encrypted: Bool = true, members: [String] = []
    ) {
        (self.account, self.kind, self.name, self.description, self.localpart) = (account, kind, name, description, localpart)
        (self.nick, self.avatar, self.encrypted, self.members) = (nick, avatar, encrypted, members)
    }
}

/// A group made: its address, and what went wrong once it existed
/// (people not invited, a picture refused), in the server's words.
public struct CreatedGroup: Hashable, Sendable {
    public var room: String
    public var notes: [String]

    public init(room: String, notes: [String] = []) {
        (self.room, self.notes) = (room, notes)
    }
}

/// New chat, Add contact, Join group, New group, the recipient picker and
/// the contact requests. Errors are thrown in the backend's words.
public struct ComposeClient: Sendable {
    /// The enabled accounts.
    public var accounts: @MainActor @Sendable () async throws -> [Account]
    /// The account's roster, itself left out.
    public var contacts: @MainActor @Sendable (_ account: String) async throws -> [Contact]
    /// The account's chats and contacts, for forwarding and invitations.
    public var recipients: @MainActor @Sendable (_ account: String) async throws -> [Recipient]
    /// Their published name, if any; throws when their server cannot be reached.
    public var lookup: @MainActor @Sendable (_ account: String, _ jid: String) async throws -> String?
    /// Add to the roster and ask to see their presence; "" leaves the name to them.
    public var addContact: @MainActor @Sendable (_ account: String, _ jid: String, _ name: String) async throws -> Void
    /// The nick rooms are joined with; "" when none is kept.
    public var defaultNick: @MainActor @Sendable (_ account: String) async -> String
    /// The account's group chat service, to browse.
    public var defaultService: @MainActor @Sendable (_ account: String) async -> String
    public var roomPreview: @MainActor @Sendable (_ account: String, _ room: String) async -> RoomPreview?
    public var discoverRooms: @MainActor @Sendable (_ account: String, _ service: String) async throws -> [ListedRoom]
    public var joinRoom: @MainActor @Sendable (_ account: String, _ room: String, _ nick: String, _ password: String?) async throws -> Void
    public var createGroup: @MainActor @Sendable (_ group: NewGroup) async throws -> CreatedGroup
    /// Every enabled account's open requests.
    public var requests: @MainActor @Sendable () async -> [ContactRequest]
    /// Ticks when a request comes, goes or is answered elsewhere.
    public var requestChanges: @MainActor @Sendable () -> AsyncStream<Void>
    /// Accept: they see us and we ask to see them. Decline: they do not.
    public var answer: @MainActor @Sendable (_ request: ContactRequest, _ accept: Bool) async -> Void
    /// Text that is no XMPP address (a Telegram @username, a Matrix ID, a phone
    /// number) as the address a gateway gives it; the reason when none does.
    public var resolve: @MainActor @Sendable (_ account: String, _ text: String) async throws -> ResolvedAddress
    /// The server's people directories asked with one line of text, their answers as one list.
    public var findPeople: @MainActor @Sendable (_ account: String, _ text: String) async throws -> [PersonHit]
    /// Our invitation (XEP-0379, `roster invite`): a one-time link whoever follows is added both ways by.
    public var invite: @MainActor @Sendable (_ account: String) async throws -> String
    /// Follow someone's invitation link: they are added, and our request goes with their token. Their address.
    public var acceptInvite: @MainActor @Sendable (_ account: String, _ link: String) async throws -> String

    public init(
        accounts: @escaping @MainActor @Sendable () async throws -> [Account],
        contacts: @escaping @MainActor @Sendable (String) async throws -> [Contact],
        recipients: @escaping @MainActor @Sendable (String) async throws -> [Recipient],
        lookup: @escaping @MainActor @Sendable (String, String) async throws -> String?,
        addContact: @escaping @MainActor @Sendable (String, String, String) async throws -> Void,
        defaultNick: @escaping @MainActor @Sendable (String) async -> String,
        defaultService: @escaping @MainActor @Sendable (String) async -> String,
        roomPreview: @escaping @MainActor @Sendable (String, String) async -> RoomPreview?,
        discoverRooms: @escaping @MainActor @Sendable (String, String) async throws -> [ListedRoom],
        joinRoom: @escaping @MainActor @Sendable (String, String, String, String?) async throws -> Void,
        createGroup: @escaping @MainActor @Sendable (NewGroup) async throws -> CreatedGroup,
        requests: @escaping @MainActor @Sendable () async -> [ContactRequest],
        requestChanges: @escaping @MainActor @Sendable () -> AsyncStream<Void>,
        answer: @escaping @MainActor @Sendable (ContactRequest, Bool) async -> Void,
        findPeople: @escaping @MainActor @Sendable (String, String) async throws -> [PersonHit] = { _, _ in [] },
        resolve: @escaping @MainActor @Sendable (String, String) async throws -> ResolvedAddress = { _, text in
            guard let jid = ResolvedAddress.matrix(text, gateway: "matrix.example.org") else { throw URLError(.badURL) }
            return ResolvedAddress(jid: jid, network: "Matrix")
        },
        invite: @escaping @MainActor @Sendable (String) async throws -> String = { "xmpp:\($0)?roster;preauth=fixture" },
        acceptInvite: @escaping @MainActor @Sendable (String, String) async throws -> String = { _, link in XMPPLink(link)?.jid ?? "" }
    ) {
        self.accounts = accounts
        self.contacts = contacts
        self.recipients = recipients
        self.lookup = lookup
        self.addContact = addContact
        self.defaultNick = defaultNick
        self.defaultService = defaultService
        self.roomPreview = roomPreview
        self.discoverRooms = discoverRooms
        self.joinRoom = joinRoom
        self.createGroup = createGroup
        self.requests = requests
        self.requestChanges = requestChanges
        self.answer = answer
        self.invite = invite
        self.findPeople = findPeople
        self.resolve = resolve
        self.acceptInvite = acceptInvite
    }
}
