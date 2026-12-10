import Foundation

/// What a contact's request does wherever it is answered, the same way (anotherim-js
/// views/request-bar.ts, views/contacts-sheet.ts).
enum ContactActions {
    /// Accept in one action: `roster approve` lets them see us and asks to see them back unless we
    /// already do or asked. The name a stranger chose for themselves is never written into the roster.
    static func approve(_ runtime: XMPPRuntime, owner: BareJID, jid: BareJID) async {
        await ContactsListViewModel.accept(runtime.api, owner: owner, jid: jid)
        await runtime.forgetSubscriptionRequest(jid, account: owner)
    }

    /// Decline a request: `roster deny`.
    static func deny(_ runtime: XMPPRuntime, owner: BareJID, jid: BareJID) async {
        await runtime.api.rosterDeny(owner.rawValue, jid: jid.rawValue)
        await runtime.forgetSubscriptionRequest(jid, account: owner)
    }
}
