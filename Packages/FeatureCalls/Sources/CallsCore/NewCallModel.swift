import AnotherModels
import Foundation
import Observation

/// New Call: every enabled account's contacts by letter, searched by name or
/// address; a contact is called with sound only or with video.
@MainActor
@Observable
public final class NewCallModel {
    public let client: CallsClient
    public private(set) var contacts: [ContactHit] = []
    public private(set) var isLoaded = false
    public var query = ""

    public init(client: CallsClient) {
        self.client = client
    }

    /// The contacts the search finds, under their first letters.
    public var sections: [LetterSection<ContactHit>] {
        let query = query.trimmingCharacters(in: .whitespaces)
        let found = contacts.filter { query.isEmpty || $0.shownName.localizedStandardContains(query) || $0.id.jid.localizedStandardContains(query) }
        return LetterSection.sections(found, name: \.shownName)
    }

    /// The same address in two accounts: each row says which account calls.
    public var showsAccounts: Bool {
        Set(contacts.map(\.id.account)).count > 1
    }

    public func load() async {
        contacts = await client.contacts()
        isLoaded = true
    }

    /// Place the call; not while one is under way. A refusal comes back as
    /// the call screen's notice.
    public func call(_ contact: ContactHit, video: Bool) {
        guard !client.state().isLive else { return }
        client.start(contact.id, video)
    }
}

public extension ContactHit {
    /// The name a list shows: theirs, else their address.
    var shownName: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? id.jid : name
    }
}
