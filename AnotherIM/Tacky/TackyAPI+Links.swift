import Foundation

// The links and the roster groups (backport WP5): `account parse_uri`, which
// says what an `xmpp:` link handed to the app asks for without acting on it,
// and `roster item` with a contact's whole list of groups, which is how a
// group is made, renamed, emptied or left (RFC 6121 2.1.2.5: a group exists
// while an item carries it).

extension TackyAPI {
    /// What an `xmpp:` link does (libtacky 1.2.0 reads every query type of
    /// XEP-0147's registry); throws on a link it does not read, among them
    /// one with no query at all (`xmpp:juliet@example.org`), which
    /// `XMPPLinkRoute.withoutQuery` reads instead.
    func accountParseUri(_ uri: String) async throws -> TackyTypes.XmppLink {
        try await backend.call(TackyWire.Account.parseUri(uri: uri))
    }

    /// Put a contact in exactly `groups`, an empty list taking them out of
    /// every group. The name is left out so libtacky keeps the stored one,
    /// and `roster item` asks for no presence, unlike `roster add`. A notify:
    /// a refusal shows only as a roster push that never comes.
    func rosterSetGroups(_ acc: String, jid: String, groups: [String]) async {
        await backend.notify(TackyWire.Roster.item(acc: acc, jid: jid, groups: groups))
    }
}
