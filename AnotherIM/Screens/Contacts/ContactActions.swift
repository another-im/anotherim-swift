import Foundation

/// What the contacts list and a contact's page do to one contact's subscription the same way
/// (anotherim-js views/contacts-sheet.ts, views/contact-info.ts).
enum ContactActions {
    /// Ask to see their presence: `roster subscribe` for someone in the roster, whose item (name,
    /// groups) stays as it is; `roster add` for someone who is not.
    static func askForPresence(_ api: TackyAPI, owner: BareJID, jid: BareJID, inRoster: Bool) async {
        if inRoster {
            await api.rosterSubscribe(owner.rawValue, jid: jid.rawValue)
        } else {
            await api.rosterAdd(owner.rawValue, jid: jid.rawValue)
        }
    }

    /// Accept a request in one action (the user's report of 2026-11-18): `roster approve` lets them
    /// see us and asks to see them back unless we already do or asked (libtacky 1.2.23). The name a
    /// stranger chose for themselves is never written into the roster (views/request-bar.ts).
    static func approve(_ runtime: XMPPRuntime, owner: BareJID, jid: BareJID) async {
        await runtime.api.rosterApprove(owner.rawValue, jid: jid.rawValue)
        await runtime.forgetSubscriptionRequest(jid, account: owner)
    }

    /// Decline a request, stop sharing presence, or revoke a pre-approval: `roster deny`.
    static func deny(_ runtime: XMPPRuntime, owner: BareJID, jid: BareJID) async {
        await runtime.api.rosterDeny(owner.rawValue, jid: jid.rawValue)
        await runtime.forgetSubscriptionRequest(jid, account: owner)
    }
}

extension PresenceContactSnapshot {
    /// A contact online, from `presence get` and `presence resources` (keyed by resource name, not
    /// full JID); one resource made of the best presence where the list has none online.
    static func online(jid: BareJID, best: TackyPresence, resources: [String: TackyPresence]) -> PresenceContactSnapshot {
        var list = resources
            .filter { $0.value.isOnline }
            .map { resource, presence in
                PresenceResourceSnapshot(
                    fullJID: resource.isEmpty ? jid.rawValue : "\(jid.rawValue)/\(resource)",
                    resource: resource,
                    show: PresenceShow(wire: presence.show),
                    status: presence.status.isEmpty ? nil : presence.status,
                    priority: presence.priority
                )
            }
            .sorted { $0.priority > $1.priority }
        if list.isEmpty {
            list = [PresenceResourceSnapshot(
                fullJID: jid.rawValue,
                resource: "",
                show: PresenceShow(wire: best.show),
                status: best.status.isEmpty ? nil : best.status,
                priority: best.priority
            )]
        }
        return PresenceContactSnapshot(
            jid: jid,
            selectedFullJID: list.first?.fullJID,
            show: PresenceShow(wire: best.show),
            status: best.status.isEmpty ? nil : best.status,
            priority: best.priority,
            resources: list
        )
    }
}
