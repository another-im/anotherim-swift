import AnotherModels
import Foundation
import Observation

/// The contacts tab: every enabled account's roster by letter, searched by
/// name or address, the count of people asking to see our status, and what
/// can be done to a contact. Read when the tab opens and again on every
/// change; a write that fails says why once, in `error`.
@MainActor
@Observable
public final class ContactsModel {
    /// One account's contacts under one letter.
    public struct Section: Identifiable, Hashable, Sendable {
        public var id: String { "\(account) \(letter)" }
        public let account: String
        public let letter: String
        public let contacts: [Contact]
        /// The first of its account's: with several accounts its header names the account.
        public let opensAccount: Bool
        /// The first with its letter: where the list's index jumps.
        public let indexed: Bool
    }

    /// Who sees whose status, and what a contact's menu offers about it.
    public enum Sharing: Hashable, Sendable {
        /// They asked to see ours: let them.
        case share
        /// We neither see theirs nor asked to.
        case ask
        /// They see ours: stop that.
        case stop
    }

    public let client: ContactsClient
    public private(set) var rosters: [AccountContacts] = []
    public private(set) var requests: [ContactRequest] = []
    public private(set) var isLoaded = false
    public var query = ""
    /// Only the contacts in this roster group; nil for everyone.
    public var group: String?
    public var error: String?

    public init(client: ContactsClient) {
        self.client = client
    }

    public var accounts: [String] { rosters.map(\.account) }

    /// More than one account: the list says whose contacts are whose.
    public var showsAccounts: Bool { rosters.count > 1 }

    /// No contact on any account.
    public var isEmpty: Bool { rosters.allSatisfy(\.contacts.isEmpty) }

    /// The contacts the search finds, each account's by letter.
    public var sections: [Section] {
        let query = query.trimmingCharacters(in: .whitespaces)
        var indexed = Set<String>()
        return rosters.flatMap { roster in
            let found = roster.contacts.filter { contact in
                (group.map(contact.groups.contains) ?? true)
                    && (query.isEmpty || contact.shownName.localizedStandardContains(query) || contact.jid.localizedStandardContains(query))
            }
            return LetterSection.sections(found, name: \.shownName).enumerated().map { offset, letters in
                Section(
                    account: roster.account, letter: letters.letter, contacts: letters.items,
                    opensAccount: offset == 0, indexed: indexed.insert(letters.letter).inserted
                )
            }
        }
    }

    /// Every roster group of every account, by name.
    public var groupNames: [String] {
        Set(rosters.flatMap { $0.contacts.flatMap(\.groups) }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// What the menu offers about status: answering their request first,
    /// then asking for theirs, then taking ours back.
    public func sharing(_ contact: Contact, account: String) -> [Sharing] {
        let asksUs = requests.contains { $0.account == account && $0.jid == contact.jid }
        var offers: [Sharing] = []
        if asksUs { offers.append(.share) }
        if !contact.requested, contact.subscription == .none || contact.subscription == .weShare { offers.append(.ask) }
        if !asksUs, contact.subscription == .mutual || contact.subscription == .weShare { offers.append(.stop) }
        return offers
    }

    // MARK: Reading

    /// Read everything, then again on every change, while the tab is up.
    public func follow() async {
        let changes = client.changes()
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func reload() async {
        do {
            rosters = try await client.contacts()
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        requests = await client.requests()
        isLoaded = true
    }

    // MARK: Writing

    public func rename(_ contact: Contact, account: String, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != contact.name else { return }
        await run(contact, account) { try await $0.rename($1, name) }
    }

    public func setGroups(_ contact: Contact, account: String, _ groups: [String]) async {
        let groups = Array(Set(groups.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        guard groups != contact.groups.sorted() else { return }
        await run(contact, account) { try await $0.setGroups($1, groups) }
    }

    public func perform(_ sharing: Sharing, _ contact: Contact, account: String) async {
        switch sharing {
        case .share: await run(contact, account) { try await $0.setSharing($1, true) }
        case .ask: await run(contact, account) { try await $0.requestSubscription($1) }
        case .stop: await run(contact, account) { try await $0.setSharing($1, false) }
        }
    }

    public func setBlocked(_ contact: Contact, account: String, _ blocked: Bool) async {
        await run(contact, account) { try await $0.setBlocked($1, blocked) }
    }

    public func remove(_ contact: Contact, account: String) async {
        await run(contact, account) { try await $0.remove($1) }
    }

    public func refreshAvatar(_ contact: Contact, account: String) async {
        await client.refreshAvatar(ChatID(account: account, jid: contact.jid))
    }

    /// The write, then the tab read again: a change event may come late or not at all.
    private func run(_ contact: Contact, _ account: String, _ work: (ContactsClient, ChatID) async throws -> Void) async {
        do {
            try await work(client, ChatID(account: account, jid: contact.jid))
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            return
        }
        await reload()
    }
}

public extension Contact {
    /// The name a list shows: the roster's, else their address.
    var shownName: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? jid : name
    }
}
