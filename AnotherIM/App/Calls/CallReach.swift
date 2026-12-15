import Foundation

/// Whether a 1:1 peer can be rung, and how sure the chat row is of it
/// (anotherim-js state/call-reach.ts, Store.reachOf). libtacky's
/// `callable` is false both when their devices online take no call and
/// when none of their devices is online; a call to the second still
/// reaches them, since the propose goes to the bare JID and their server
/// can push it to a phone.
enum CallReach: Equatable {
    /// The row says they can take one.
    case ready
    /// A contact of ours with nothing online that we can see: rung after a confirm.
    case offline
    /// Nothing to ring: a room, a room PM, a secret chat, a bot, a Matrix chat
    /// whose gateway takes no calls, a stranger, ourselves, a contact online
    /// whose devices take no call, or anyone while our account is not connected.
    case unreachable

    init(_ row: ChatEntry?, owner: BareJID, connected: Bool) {
        guard connected, let row, !row.isRoom, row.kind != "secret", row.kind != "mtproto",
              !row.raw["pm"].boolValue, !row.jid.contains("/"),
              !row.selfChat, row.jid.lowercased() != owner.rawValue.lowercased()
        else {
            self = .unreachable
            return
        }
        if row.callable {
            self = .ready
        } else if row.raw["matrix"]["gateway"].boolValue || row.raw["bot"].boolValue || row.source != "roster" {
            self = .unreachable
        } else {
            let presence = row.raw["presence"].stringValue
            self = presence.isEmpty || presence == "offline" ? .offline : .unreachable
        }
    }

    // the words, anotherim-js's

    static var cannotCall: String {
        String(localized: "Call.reach.cannot", defaultValue: "This contact cannot take a call right now")
    }

    static func offlineHint(_ name: String) -> String {
        String(localized: "Call.reach.offline", defaultValue: "\(name) appears to be offline")
    }

    static func offlineQuestion(_ name: String) -> String {
        String(localized: "Call.reach.offlineQuestion", defaultValue: "\(name) appears to be offline. Call anyway?")
    }
}
