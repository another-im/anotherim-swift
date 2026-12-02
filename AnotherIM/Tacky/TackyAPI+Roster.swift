import Foundation

// MARK: - Roster, presence, names

extension TackyAPI {
    func rosterRequest(_ acc: String) async {
        await backend.tell(TackyWire.Roster.request(acc: acc))
    }

    func rosterGet(_ acc: String) async throws -> [RosterItem] {
        try await backend.request(TackyWire.Roster.get(acc: acc)).arrayValue.map(RosterItem.init)
    }

    /// What an address is before it is added or followed: a person, a gateway's user, a room, a
    /// service, an unreachable server or no address (`roster identify`, asked through our server).
    func rosterIdentify(_ acc: String, address: String) async throws -> TackyTypes.AddressIdentity {
        try await backend.call(TackyWire.Roster.identify(acc: acc, address: address))
    }

    /// Add and ask for their presence; leave `name` out when empty.
    func rosterAdd(_ acc: String, jid: String, name: String? = nil) async {
        await backend.notify(TackyWire.Roster.add(acc: acc, jid: jid, name: name.flatMap { $0.isEmpty ? nil : $0 }))
    }

    func rosterRename(_ acc: String, jid: String, name: String) async {
        await backend.notify(TackyWire.Roster.item(acc: acc, jid: jid, name: name))
    }

    func rosterRemove(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.remove(acc: acc, jid: jid))
    }

    func rosterApprove(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.approve(acc: acc, jid: jid))
    }

    func rosterDeny(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.deny(acc: acc, jid: jid))
    }

    /// Withdraw our request, or stop receiving their presence (`unsubscribe`).
    func rosterUnsubscribe(_ acc: String, jid: String) async {
        await backend.notify(TackyWire.Roster.unsubscribe(acc: acc, jid: jid))
    }

    /// Approve their subscription before they ask (RFC 6121 3.4); throws
    /// where the server has no pre-approval, having sent nothing.
    func rosterPreapprove(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Roster.preapprove(acc: acc, jid: jid))
    }

    /// XEP-0379: a one-time `xmpp:` URI to hand someone in person.
    func rosterInvite(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Roster.invite(acc: acc)).stringValue
    }

    /// Accept an invitation link; answers the bare JID.
    func rosterAcceptInvite(_ acc: String, uri: String) async throws -> String {
        try await backend.request(TackyWire.Roster.acceptInvite(acc: acc, uri: uri)).stringValue
    }

    /// XEP-0012: how long ago the contact was last online, as their server
    /// answers (libtacky 1.1.5); throws its refusal.
    func rosterLastActivity(_ acc: String, jid: String) async throws -> TackyTypes.LastActivity {
        try await backend.call(TackyWire.Roster.lastActivity(acc: acc, jid: jid))
    }

    func presenceGet(_ acc: String, jid: String) async throws -> TackyPresence {
        TackyPresence(try await backend.request(TackyWire.Presence.get(acc: acc, jid: jid)))
    }

    func presenceResources(_ acc: String, jid: String) async throws -> [String: TackyPresence] {
        try await backend.request(TackyWire.Presence.resources(acc: acc, jid: jid)).objectValue.mapValues(TackyPresence.init)
    }

    /// Our own presence as last set: `show`, `status`, `priority`. The
    /// backend keeps it in the account's settings and sends it at every bind.
    func presenceOwn(_ acc: String) async throws -> JSONValue {
        try await backend.request(TackyWire.Presence.own(acc: acc))
    }

    /// Set our presence (`available`, `chat`, `away`, `xa`, `dnd`) and its
    /// text; `""` clears the text. Kept across restarts; sent now when the
    /// stream is up, at the next bind otherwise.
    func presenceSet(_ acc: String, show: String = "available", status: String) async throws {
        _ = try await backend.request(TackyWire.Presence.set(acc: acc, show: show, status: status))
    }

    func presenceIsOnline(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request(TackyWire.Presence.isOnline(acc: acc, jid: jid)).boolValue
    }

    func nickGet(_ acc: String, jid: String) async throws -> String {
        try await backend.request(TackyWire.Nick.get(acc: acc, jid: jid)).stringValue
    }

    /// A request: a save is done when this replies.
    func nickSet(_ acc: String, nick: String) async throws {
        _ = try await backend.request(TackyWire.Nick.set(acc: acc, nick: nick))
    }

    func nickPublish(_ acc: String, nick: String) async throws {
        _ = try await backend.request(TackyWire.Nick.publish(acc: acc, nick: nick))
    }

    /// Their public vCard: the schema's VcardCard, the card's common fields
    /// with `email` and `tel` as lists, of which the app reads the four name
    /// fields (`fn`, `given`, `family`, `nickname`).
    func vcardFetch(_ acc: String, jid: String) async throws -> VCardInfo {
        VCardInfo(card: try await backend.call(TackyWire.Vcard.fetch(acc: acc, jid: jid)))
    }

    /// The account's own cached vCard (`fetched` false before the first
    /// fetch). vcard.tcl's `get` has no `-jid`: a contact's card is `vcardFetch`.
    func vcardOwn(_ acc: String) async throws -> VCardInfo {
        VCardInfo(try await backend.request(TackyWire.Vcard.get(acc: acc)))
    }

    func vcardSetName(_ acc: String, fullName: String, given: String, family: String, nickname: String) async throws {
        _ = try await backend.request(TackyWire.Vcard.setName(acc: acc, family: family, fn: fullName, given: given, nickname: nickname))
    }

    func vcardClearName(_ acc: String) async throws {
        _ = try await backend.request(TackyWire.Vcard.clearName(acc: acc))
    }

    /// Who sees our profile (since 1.2.1): `contacts`, `basic` (picture and
    /// nick public) or `public`; never chosen, the card's own access.
    func vcardVisibility(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Vcard.visibility(acc: acc)).stringValue
    }

    /// Sets the level on the avatar's and the nick's nodes and the vCard.
    func vcardSetVisibility(_ acc: String, level: String) async throws {
        _ = try await backend.request(TackyWire.Vcard.setVisibility(acc: acc, level: level))
    }
}
