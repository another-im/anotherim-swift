import Foundation

/// A bare JID (`local@domain` or `domain`), lowercased, with no resource.
///
/// The backend does the real normalisation (stringprep, the `?join` suffix
/// of a room); this type only refuses what cannot be a JID at all, so a
/// screen can validate what is typed before sending it.
struct BareJID: Comparable, Hashable, Identifiable, Sendable, Codable {
    let rawValue: String

    init(_ rawValue: String) throws {
        let candidate = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, !candidate.contains("/"), !candidate.contains(" "),
              !candidate.hasPrefix("@"), !candidate.hasSuffix("@"),
              candidate.filter({ $0 == "@" }).count <= 1
        else {
            throw XMPPError.invalidJID(rawValue)
        }
        let atIndex = candidate.firstIndex(of: "@")
        let domain = atIndex.map { String(candidate[candidate.index(after: $0)...]) } ?? candidate
        guard !domain.isEmpty, !domain.hasPrefix("."), !domain.hasSuffix("."), !domain.contains("@") else {
            throw XMPPError.invalidJID(rawValue)
        }
        self.rawValue = candidate.lowercased()
    }

    /// The bare JID a chat row names, with a room's `?join` suffix taken off.
    init(chat: String) throws {
        try self.init(ChatEntry.stripJoin(chat))
    }

    var id: String {
        rawValue
    }

    var localpart: String? {
        guard let separator = rawValue.firstIndex(of: "@") else { return nil }
        return String(rawValue[..<separator])
    }

    var domain: String {
        guard let separator = rawValue.firstIndex(of: "@") else { return rawValue }
        return String(rawValue[rawValue.index(after: separator)...])
    }

    static func < (lhs: BareJID, rhs: BareJID) -> Bool {
        lhs.rawValue.localizedCaseInsensitiveCompare(rhs.rawValue) == .orderedAscending
    }
}

/// Where an account's session stands, from `conn State` and the errors
/// around it (connection.tcl: `disconnected | connecting | authenticating |
/// binding | connected | waiting | suspended`).
enum XMPPConnectionState: Equatable, Sendable {
    /// Not enabled, or never dialled.
    case stopped
    case connecting
    case authenticating
    /// `binding`: resource bind and the catch-up before the session is usable.
    case synchronizing
    case ready
    case suspended
    /// `waiting`: reconnecting in `retryInMilliseconds`, after `attempt` failures.
    case reconnecting(attempt: UInt32, retryInMilliseconds: UInt32)
    /// The last `conn AuthError`, `ConnError` or `Disconnected`, in the backend's words.
    case failed(XMPPError)

    init(wire state: TackyConnState, retryIn: Int = 0, attempt: Int = 0) {
        switch state {
        case .disconnected: self = .stopped
        case .connecting: self = .connecting
        case .authenticating: self = .authenticating
        case .binding: self = .synchronizing
        case .connected: self = .ready
        case .suspended: self = .suspended

        // Held for the network, not failed and not counting down: the
        // suspended word until the screen gains one of its own.
        case .offline: self = .suspended
        case .waiting: self = .reconnecting(attempt: UInt32(max(attempt, 0)), retryInMilliseconds: UInt32(max(retryIn, 0)))
        }
    }

    var permitsOnlineActions: Bool {
        switch self {
        case .synchronizing, .ready:
            return true

        default:
            return false
        }
    }

    var isLive: Bool {
        switch self {
        case .stopped, .failed:
            return false

        default:
            return true
        }
    }
}

// MARK: - Roster and presence, as the screens read them

enum RosterSubscription: Equatable, Sendable {
    case none
    case to
    case from
    case both

    init(wire: String) {
        switch wire {
        case "to": self = .to
        case "from": self = .from
        case "both": self = .both
        default: self = .none
        }
    }
}

enum RosterAsk: Equatable, Sendable {
    case none
    case subscribe

    init(wire: String) {
        self = wire == "subscribe" ? .subscribe : .none
    }
}

/// One contact of the roster, from a `roster_item` row.
struct RosterContactSnapshot: Comparable, Equatable, Identifiable, Sendable {
    let jid: BareJID
    let name: String?
    let subscription: RosterSubscription
    let ask: RosterAsk
    let approved: Bool
    let groups: [String]

    init(jid: BareJID, name: String?, subscription: RosterSubscription, ask: RosterAsk, approved: Bool, groups: [String]) {
        self.jid = jid
        self.name = name
        self.subscription = subscription
        self.ask = ask
        self.approved = approved
        self.groups = groups
    }

    init?(_ item: RosterItem) {
        guard let jid = try? BareJID(item.jid) else { return nil }
        self.init(
            jid: jid,
            name: item.name.isEmpty ? nil : item.name,
            subscription: RosterSubscription(wire: item.subscription),
            ask: RosterAsk(wire: item.ask),
            approved: item.approved,
            groups: item.groups
        )
    }

    var id: BareJID {
        jid
    }

    static func < (lhs: RosterContactSnapshot, rhs: RosterContactSnapshot) -> Bool {
        let lhsValue = lhs.name ?? lhs.jid.rawValue
        let rhsValue = rhs.name ?? rhs.jid.rawValue
        return lhsValue.localizedCaseInsensitiveCompare(rhsValue) == .orderedAscending
    }
}

struct RosterSnapshot: Equatable, Sendable {
    let items: [RosterContactSnapshot]

    init(items: [RosterContactSnapshot]) {
        self.items = items
    }

    init(_ rows: [RosterItem]) {
        items = rows.compactMap(RosterContactSnapshot.init).sorted()
    }
}

enum PresenceShow: Equatable, Sendable {
    case available
    case chat
    case away
    case extendedAway
    case doNotDisturb

    init(wire: String) {
        switch wire {
        case "chat": self = .chat
        case "away": self = .away
        case "xa": self = .extendedAway
        case "dnd": self = .doNotDisturb
        default: self = .available
        }
    }

    /// The show as the wire words it; "" for plain available.
    var wire: String {
        switch self {
        case .available: ""
        case .chat: "chat"
        case .away: "away"
        case .extendedAway: "xa"
        case .doNotDisturb: "dnd"
        }
    }
}

struct PresenceResourceSnapshot: Equatable, Identifiable, Sendable {
    let fullJID: String
    let resource: String
    let show: PresenceShow
    let status: String?
    let priority: Int

    var id: String {
        fullJID
    }
}

/// A contact's presence: the best resource and every resource, from
/// `presence get` and `presence resources`.
struct PresenceContactSnapshot: Equatable, Identifiable, Sendable {
    let jid: BareJID
    let selectedFullJID: String?
    let show: PresenceShow
    let status: String?
    let priority: Int
    let resources: [PresenceResourceSnapshot]

    var id: BareJID {
        jid
    }

    var isAvailable: Bool {
        !resources.isEmpty
    }

    static func offline(_ jid: BareJID) -> PresenceContactSnapshot {
        PresenceContactSnapshot(jid: jid, selectedFullJID: nil, show: .available, status: nil, priority: 0, resources: [])
    }

    init(jid: BareJID, selectedFullJID: String?, show: PresenceShow, status: String?, priority: Int, resources: [PresenceResourceSnapshot]) {
        self.jid = jid
        self.selectedFullJID = selectedFullJID
        self.show = show
        self.status = status
        self.priority = priority
        self.resources = resources
    }

    /// `resources` as `presence resources` answers it: keyed by the
    /// **resource name** (presencemod.tcl), not the full JID; a key that
    /// already carries the bare JID is taken as a full JID.
    init(jid: BareJID, best: TackyPresence, resources: [String: TackyPresence]) {
        let list = resources
            .filter { $0.value.isOnline }
            .map { key, presence -> PresenceResourceSnapshot in
                let resource: String
                let fullJID: String
                if let slash = key.firstIndex(of: "/"), key.hasPrefix(jid.rawValue) {
                    resource = String(key[key.index(after: slash)...])
                    fullJID = key
                } else {
                    resource = key
                    fullJID = key.isEmpty ? jid.rawValue : "\(jid.rawValue)/\(key)"
                }
                return PresenceResourceSnapshot(
                    fullJID: fullJID,
                    resource: resource,
                    show: PresenceShow(wire: presence.show),
                    status: presence.status.isEmpty ? nil : presence.status,
                    priority: presence.priority
                )
            }
            .sorted { $0.priority > $1.priority }
        self.init(
            jid: jid,
            selectedFullJID: list.first?.fullJID,
            show: PresenceShow(wire: best.show),
            status: best.status.isEmpty ? nil : best.status,
            priority: best.priority,
            resources: best.isOnline ? list : []
        )
    }
}

struct VCardSnapshot: Equatable, Sendable {
    let jid: BareJID
    let fullName: String?
    let nickname: String?

    init(jid: BareJID, fullName: String?, nickname: String?) {
        self.jid = jid
        self.fullName = fullName
        self.nickname = nickname
    }

    init(jid: BareJID, _ info: VCardInfo) {
        self.init(
            jid: jid,
            fullName: info.fullName.isEmpty ? nil : info.fullName,
            nickname: info.nickname.isEmpty ? nil : info.nickname
        )
    }
}

/// A JID as text, taken apart as written, nothing checked or lowercased:
/// a full JID's bare part and resource, a bare JID's localpart and domain.
enum JIDText {
    /// Everything before the first `/`.
    static func bare(_ jid: String) -> String {
        jid.firstIndex(of: "/").map { String(jid[..<$0]) } ?? jid
    }

    /// Everything after the first `/`; nil when there is none or it is empty.
    static func resource(_ jid: String) -> String? {
        guard let slash = jid.firstIndex(of: "/") else { return nil }
        let resource = String(jid[jid.index(after: slash)...])
        return resource.isEmpty ? nil : resource
    }

    /// Everything before the first `@`, the whole text without one (a domain).
    static func localpart(_ jid: String) -> String {
        jid.firstIndex(of: "@").map { String(jid[..<$0]) } ?? jid
    }

    /// Everything after the first `@`, the whole text without one.
    static func domain(_ jid: String) -> String {
        jid.firstIndex(of: "@").map { String(jid[jid.index(after: $0)...]) } ?? jid
    }
}
