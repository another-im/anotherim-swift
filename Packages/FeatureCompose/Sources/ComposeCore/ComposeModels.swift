import AnotherModels
import Foundation
import Observation

/// New chat: one account's contacts by letter, a search over names and
/// addresses, and a typed address that is no contact offered as a chat of
/// its own. With more than one account, the account is picked first.
@MainActor
@Observable
public final class NewChatModel {
    public let client: ComposeClient
    public private(set) var accounts: [Account] = []
    public private(set) var account: String?
    public private(set) var contacts: [Contact] = []
    public private(set) var isLoaded = false
    public var query = ""
    public var error: String?

    public init(client: ComposeClient) {
        self.client = client
    }

    public var showsAccounts: Bool { accounts.count > 1 }

    /// The contacts the search finds, under their first letters.
    public var sections: [LetterSection<Contact>] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return LetterSection.sections(contacts.filter { $0.matches(query) }, name: \.shownName)
    }

    /// The search holds an address that is no contact: a chat with it can be opened.
    public var addressOffer: String? {
        guard let jid = Address.person(query), !contacts.contains(where: { $0.jid == jid }) else { return nil }
        return jid
    }

    public func load() async {
        do {
            accounts = try await client.accounts()
            if account == nil || !accounts.contains(where: { $0.jid == account }) {
                account = accounts.first?.jid
            }
            try await loadContacts()
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        isLoaded = true
    }

    public func choose(account: String) async {
        guard account != self.account else { return }
        self.account = account
        contacts = []
        do {
            try await loadContacts()
        } catch {
            self.error = error.localizedDescription
        }
    }

    public func chat(with jid: String) -> ChatID? {
        account.map { ChatID(account: $0, jid: jid) }
    }

    private func loadContacts() async throws {
        guard let account else { return }
        contacts = try await client.contacts(account).filter { $0.jid != account }
    }
}

/// Find People: the server's people directories, asked with one line of text.
@MainActor
@Observable
public final class FindPeopleModel {
    public let client: ComposeClient
    public let account: String
    public var query = ""
    public private(set) var hits: [PersonHit] = []
    public private(set) var isSearching = false
    /// Searched at least once: "nobody found" may be said.
    public private(set) var searched = false
    public var error: String?

    public init(client: ComposeClient, account: String) {
        (self.client, self.account) = (client, account)
    }

    public func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            hits = try await client.findPeople(account, text)
            error = nil
        } catch {
            hits = []
            self.error = error.localizedDescription
        }
        searched = true
    }
}

/// Add contact: an address, read as typed and looked up after a pause (its
/// server must answer; a published name is offered for the name field), and
/// an optional name. One's own address opens the chat with oneself.
@MainActor
@Observable
public final class AddContactModel {
    public enum Check: Equatable, Sendable {
        case none, checking
        /// Their server answered; their published name, if any.
        case found(String?)
        /// No XMPP address, but a gateway reaches it: the network's name.
        case reached(String)
        case failed(String)
    }

    public let client: ComposeClient
    public let account: String
    public var address = "" {
        didSet {
            guard address != oldValue else { return }
            resolved = nil
            if Address.person(address) != Address.person(oldValue) || Address.person(address) == nil { check = .none }
        }
    }
    /// What a gateway made of text that is no XMPP address.
    public private(set) var resolved: ResolvedAddress?
    public var name = ""
    public private(set) var check = Check.none
    public private(set) var isSaving = false
    public var error: String?
    /// A scanned or pasted invitation waiting for the user's word.
    public var invitation: Invitation?

    public init(client: ComposeClient, account: String, address: String = "", name: String = "") {
        (self.client, self.account, self.address, self.name) = (client, account, address, name)
    }

    public var jid: String? { Address.person(address) ?? resolved?.jid }

    /// The name their server publishes, to stand in the empty name field.
    public var suggestedName: String? {
        if case .found(let name) = check { return name }
        return nil
    }

    public var canSave: Bool {
        guard jid != nil, !isSaving else { return false }
        if case .failed = check { return false }
        return true
    }

    /// Ask their server, or a gateway for text that is no address; the view calls it after the typing stops.
    public func lookUp() async {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if Address.person(address) == nil, !text.isEmpty {
            check = .checking
            do {
                let found = try await client.resolve(account, text)
                guard text == address.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                resolved = found
                check = .reached(found.network)
            } catch is CancellationError {
                if check == .checking { check = .none }
            } catch {
                guard text == address.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                check = .failed(error.localizedDescription)
            }
            return
        }
        guard let jid, jid != account else { return }
        check = .checking
        do {
            let found = try await client.lookup(account, jid)
            guard jid == self.jid else { return }
            check = .found(found)
        } catch is CancellationError {
            if check == .checking { check = .none }
        } catch {
            guard jid == self.jid else { return }
            check = .failed(error.localizedDescription)
        }
    }

    /// A code scanned or a link pasted: an invitation waits for the user's
    /// word (`invitation`, then `accept`), since accepted it makes us mutual
    /// contacts at once (#26, as a link from outside, #18); a plain contact
    /// link fills the fields.
    public func use(_ code: String) async -> ChatID? {
        guard let link = XMPPLink(code) else {
            address = code
            return nil
        }
        switch link.action {
        case .invitation:
            invitation = Invitation(account: account, inviter: link.jid, uri: code)
        case .addContact(let name):
            address = link.jid
            if let name { self.name = name }
        default:
            address = link.jid
        }
        return nil
    }

    /// The invitation the user said Add to: the chat to open, nil when
    /// refused (`error` says why).
    public func accept(_ invitation: Invitation) async -> ChatID? {
        self.invitation = nil
        isSaving = true
        defer { isSaving = false }
        do {
            return ChatID(account: invitation.account, jid: try await client.acceptInvite(invitation.account, invitation.uri))
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// The chat to open once added; nil when refused (`error` says why).
    public func save() async -> ChatID? {
        guard let jid, canSave else { return nil }
        if jid == account { return ChatID(account: account, jid: jid) }
        isSaving = true
        defer { isSaving = false }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await client.addContact(account, jid, typed.isEmpty ? (suggestedName ?? "") : typed)
            return ChatID(account: account, jid: jid)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

/// Join group: an address or a link (its password taken from it), the
/// room's own description once it answers, the nick, a password when the
/// room wants one, and the service's directory to pick from.
@MainActor
@Observable
public final class JoinGroupModel {
    public let client: ComposeClient
    public let account: String
    public var address = "" {
        didSet {
            guard Address.room(address)?.room != Address.room(oldValue)?.room else { return }
            preview = nil
            if let password = Address.room(address)?.password { self.password = password }
        }
    }
    public var nick = ""
    public var password = ""
    public var service = ""
    public private(set) var preview: RoomPreview?
    public private(set) var rooms: [ListedRoom]?
    public private(set) var isBrowsing = false
    public private(set) var browseError: String?
    public private(set) var isJoining = false
    public var error: String?

    public init(client: ComposeClient, account: String, address: String = "") {
        (self.client, self.account) = (client, account)
        self.address = address
        if let password = Address.room(address)?.password { self.password = password }
    }

    public var room: String? { Address.room(address)?.room }

    public var needsPassword: Bool {
        preview?.passwordProtected == true || !password.isEmpty
    }

    public var canJoin: Bool {
        room != nil && !nick.trimmingCharacters(in: .whitespaces).isEmpty && !isJoining
    }

    /// The nick and the service to browse, as the account keeps them.
    public func start() async {
        if nick.isEmpty {
            let kept = await client.defaultNick(account)
            nick = kept.isEmpty ? (account.split(separator: "@").first.map(String.init) ?? "") : kept
        }
        if service.isEmpty { service = await client.defaultService(account) }
    }

    /// The room's description; the view calls it after the typing stops.
    public func lookUp() async {
        guard let room else { return }
        let found = await client.roomPreview(account, room)
        if room == self.room { preview = found }
    }

    public func browse() async {
        let service = service.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !service.isEmpty else { return }
        isBrowsing = true
        browseError = nil
        defer { isBrowsing = false }
        do {
            rooms = try await client.discoverRooms(account, service)
        } catch {
            rooms = nil
            browseError = error.localizedDescription
        }
    }

    public func pick(_ room: ListedRoom) {
        address = room.jid
    }

    /// The room's chat once joined; nil when refused (`error` says why).
    public func join() async -> ChatID? {
        guard let room, canJoin else { return nil }
        isJoining = true
        defer { isJoining = false }
        do {
            try await client.joinRoom(account, room, nick.trimmingCharacters(in: .whitespacesAndNewlines), password.isEmpty ? nil : password)
            return ChatID(account: account, jid: room)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

/// New group: the members first (any number, none too), then the name, the
/// picture, the kind and, for a private group, encryption. A channel needs
/// an address of its own; a private group gets a random one.
@MainActor
@Observable
public final class NewGroupModel {
    public let client: ComposeClient
    public let account: String
    public private(set) var contacts: [Contact] = []
    public var query = ""
    public private(set) var selected: [String] = []
    public var kind = NewGroup.Kind.privateGroup
    public var name = ""
    public var details = ""
    public var localpart = ""
    public var nick = ""
    public var avatar: Data?
    public var encrypted = true
    public private(set) var isCreating = false
    public var error: String?

    public init(client: ComposeClient, account: String) {
        (self.client, self.account) = (client, account)
    }

    public var sections: [LetterSection<Contact>] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return LetterSection.sections(contacts.filter { !$0.blocked && $0.matches(query) }, name: \.shownName)
    }

    public var chosen: [Contact] {
        selected.compactMap { jid in contacts.first { $0.jid == jid } }
    }

    public func isSelected(_ contact: Contact) -> Bool { selected.contains(contact.jid) }

    public func toggle(_ contact: Contact) {
        if let index = selected.firstIndex(of: contact.jid) {
            selected.remove(at: index)
        } else {
            selected.append(contact.jid)
        }
    }

    public var canCreate: Bool {
        guard !isCreating, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return kind == .privateGroup || Address.isValidLocalpart(localpart.trimmingCharacters(in: .whitespaces))
    }

    public func load() async {
        do {
            contacts = try await client.contacts(account).filter { $0.jid != account }
        } catch {
            self.error = error.localizedDescription
        }
        if nick.isEmpty {
            let kept = await client.defaultNick(account)
            nick = kept.isEmpty ? (account.split(separator: "@").first.map(String.init) ?? "") : kept
        }
    }

    /// The group made, with what went wrong after it existed; nil when it
    /// could not be made (`error` says why).
    public func create() async -> CreatedGroup? {
        guard canCreate else { return nil }
        isCreating = true
        defer { isCreating = false }
        let group = NewGroup(
            account: account, kind: kind, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: details.trimmingCharacters(in: .whitespacesAndNewlines),
            localpart: kind == .publicChannel ? localpart.trimmingCharacters(in: .whitespaces).lowercased() : nil,
            nick: nick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (account.split(separator: "@").first.map(String.init) ?? "me") : nick,
            avatar: avatar, encrypted: kind == .privateGroup && encrypted, members: selected
        )
        do {
            return try await client.createGroup(group)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

/// Picking where to send: chats and contacts, searched, one or many.
@MainActor
@Observable
public final class RecipientPickerModel {
    public let multiple: Bool
    public private(set) var recipients: [Recipient]
    public var query = ""
    public private(set) var selected: [ChatID] = []
    public var error: String?
    private let excluded: Set<ChatID>

    public init(recipients: [Recipient] = [], multiple: Bool = true, excluded: Set<ChatID> = []) {
        self.multiple = multiple
        self.excluded = excluded
        self.recipients = recipients.filter { !excluded.contains($0.id) }
    }

    public var shown: [Recipient] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return recipients }
        return recipients.filter { $0.title.localizedStandardContains(query) || $0.id.jid.localizedStandardContains(query) }
    }

    public func isSelected(_ recipient: Recipient) -> Bool { selected.contains(recipient.id) }

    /// One more or one less; a single choice replaces the one before.
    public func toggle(_ recipient: Recipient) {
        if let index = selected.firstIndex(of: recipient.id) {
            selected.remove(at: index)
        } else if multiple {
            selected.append(recipient.id)
        } else {
            selected = [recipient.id]
        }
    }

    public func load(from client: ComposeClient, account: String) async {
        do {
            recipients = try await client.recipients(account).filter { !excluded.contains($0.id) }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// People asking to be contacts, on every enabled account.
@MainActor
@Observable
public final class ContactRequestsModel {
    public let client: ComposeClient
    public private(set) var requests: [ContactRequest] = []
    private var isWatching = false

    public init(client: ComposeClient) {
        self.client = client
    }

    public var showsAccounts: Bool { Set(requests.map(\.account)).count > 1 }

    /// Load, then read again on every change until the task is cancelled.
    public func watch() async {
        guard !isWatching else { return }
        isWatching = true
        defer { isWatching = false }
        await load()
        for await _ in client.requestChanges() {
            await load()
        }
    }

    public func load() async {
        requests = await client.requests()
    }

    public func answer(_ request: ContactRequest, accept: Bool) async {
        requests.removeAll { $0 == request }
        await client.answer(request, accept)
    }
}

/// A pre-authorized `?roster;preauth=` link or code waiting for the user's word.
public struct Invitation: Equatable, Sendable {
    public let account: String
    public let inviter: String
    public let uri: String

    public init(account: String, inviter: String, uri: String) {
        (self.account, self.inviter, self.uri) = (account, inviter, uri)
    }
}
