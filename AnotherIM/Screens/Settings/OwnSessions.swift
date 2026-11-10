import Foundation

/// Our account's sessions (anotherim-js state/sessions.ts and
/// state/this-device.ts), for the account page's Sessions screen.
///
/// Two sources: XEP-0494 Client Access Management (`clients supported` and
/// `clients list`, which also speak Prosody's pre-XEP namespace): every
/// client that signed in or holds a grant, connected or not; and, where the
/// server answers neither, our own presence resources: only the devices
/// online now. anotherim-server's mod_client_access adds each client's live
/// sessions (resource, address, state, since), its push registrations and
/// the address it last came from, which libtacky hands on. A client whose
/// session's resource is the one this device bound is this device; without
/// sessions, the client listed by our XEP-0388 user-agent id is.
struct OwnSession: Identifiable, Equatable, Sendable {
    /// The XEP-0494 client id `clients revoke` takes; "" for a presence resource.
    let clientID: String
    /// The software's name, else the client's name from caps, else the resource.
    let name: String
    /// The user agent's device name, when the name is the software's.
    let device: String
    /// The XEP-0030 client type: pc, phone, tablet, web; "" when unknown.
    let form: String
    let platform: String
    /// The address it connects from, when the server says.
    let ip: String
    let resource: String
    /// Online now: a connected client with a live session, or an online resource.
    let connected: Bool
    /// Connected by the XEP, but every session waits to resume (XEP-0198).
    let hibernated: Bool
    /// When its live session began.
    let since: Date?
    let firstSeen: Date?
    let lastSeen: Date?
    /// It holds a push registration (XEP-0357).
    let push: Bool
    /// XEP-0319 idle since, microseconds; 0 in use.
    let idleSince: Int64
    /// This is the device the app runs on.
    let here: Bool

    var id: String {
        clientID.isEmpty ? "resource/\(resource)" : clientID
    }

    /// Another device's access can be ended; this one's is signed out on
    /// the account page instead.
    var canRevoke: Bool {
        !clientID.isEmpty && !here
    }
}

/// What the Sessions screen draws.
struct OwnSessionList: Equatable, Sendable {
    /// The server answered XEP-0494 with its list of clients.
    let managed: Bool
    /// Online now: this device first, then the ones in use, then by last use.
    let online: [OwnSession]
    /// Signed in but not connected: hibernated sessions and clients holding a grant.
    let signedIn: [OwnSession]
}

/// An online resource of ours, from `presence resources`.
struct OwnResource: Equatable, Sendable {
    let resource: String
    let form: String
    let client: String
    let os: String
    let idleSince: Int64

    init(resource: String, form: String = "", client: String = "", os: String = "", idleSince: Int64 = 0) {
        self.resource = resource
        self.form = form
        self.client = client
        self.os = os
        self.idleSince = idleSince
    }

    init(resource: String, presence: TackyPresence) {
        self.init(
            resource: resource,
            form: presence.raw["client_form"].stringValue,
            client: presence.clientName,
            os: presence.raw["client"]["os"].stringValue,
            idleSince: presence.idleSince
        )
    }
}

/// What tells this device apart: the resource bound now and the user-agent id.
struct ThisDevice: Equatable, Sendable {
    let resource: String
    let userAgentID: String

    static let none = ThisDevice(resource: "", userAgentID: "")

    init(resource: String, userAgentID: String) {
        self.resource = resource
        self.userAgentID = userAgentID
    }

    /// From `conn bound_jid`'s full JID.
    init(boundJID: String, userAgentID: String) {
        let resource = boundJID.firstIndex(of: "/").map { String(boundJID[boundJID.index(after: $0)...]) } ?? ""
        self.init(resource: resource, userAgentID: userAgentID)
    }

    func isThisResource(_ resource: String) -> Bool {
        !resource.isEmpty && resource == self.resource
    }

    /// Our user-agent id, alone or after a `kind/` prefix (Prosody's `client/<id>`).
    func isThisClient(_ id: String) -> Bool {
        !id.isEmpty && !userAgentID.isEmpty && (id == userAgentID || id.hasSuffix("/\(userAgentID)"))
    }
}

enum OwnSessions {
    /// The list from a `clients list` reply (nil: the server lists no
    /// clients) and our online resources (`buildSessions`).
    static func build(clients: [TackyTypes.Client]?, resources: [OwnResource], me: ThisDevice) -> OwnSessionList {
        guard let clients else {
            return OwnSessionList(
                managed: false,
                online: resources.map { session(from: $0, me: me) }.sorted(by: onlineOrder),
                signedIn: []
            )
        }
        let all = clients.map { session(from: $0, resources: resources, me: me) }
        return OwnSessionList(
            managed: true,
            online: all.filter(\.connected).sorted(by: onlineOrder),
            signedIn: all.filter { !$0.connected }.sorted(by: seenOrder)
        )
    }

    /// The device form and the operating system read from a user agent's
    /// words, for a client the server does not tie to a resource.
    static func guessPlatform(_ words: String) -> (form: String, platform: String) {
        let tokens = Set(words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        func any(_ names: String...) -> Bool { names.contains { tokens.contains($0) } }
        if any("android") { return ("phone", "Android") }
        if any("ipad") { return ("tablet", "iPadOS") }
        if any("iphone", "ios") { return ("phone", "iOS") }
        if any("tab", "tablet") { return ("tablet", "") }
        if any("windows", "win32", "win64") { return ("pc", "Windows") }
        if any("macos", "macbook", "imac", "darwin") || words.lowercased().contains("mac os") { return ("pc", "macOS") }
        if any("linux", "ubuntu", "debian", "fedora", "arch") { return ("pc", "Linux") }
        if any("web", "browser", "firefox", "chrome", "chromium", "safari") { return ("web", "") }
        return ("", "")
    }

    /// An ISO 8601 stamp, with or without fractional seconds; nil for none.
    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    private struct Live {
        let resource: String
        let state: String
        let ip: String
        let since: String
    }

    private static func session(from client: TackyTypes.Client, resources: [OwnResource], me: ThisDevice) -> OwnSession {
        // mod_client_access's live sessions; a flat resource (and state, ip) read the same way.
        var live = (client.sessions ?? []).map {
            Live(resource: $0.resource ?? "", state: $0.state ?? "", ip: $0.ip ?? "", since: $0.since ?? "")
        }
        let flatResource = client.raw["resource"].stringValue
        let flatState = client.raw["state"].stringValue
        if live.isEmpty, !flatResource.isEmpty || !flatState.isEmpty {
            live.append(Live(resource: flatResource, state: flatState, ip: client.raw["ip"].stringValue, since: ""))
        }
        let mine = live.first { me.isThisResource($0.resource) }
        let awake = live.filter { $0.state != "hibernated" }
        let lead = mine ?? awake.first ?? live.first
        let online = resources.first { resource in live.contains { $0.resource == resource.resource } }
        let software = client.software ?? ""
        let device = client.device ?? ""
        let guess = guessPlatform("\(software) \(device)")
        // Connected by the XEP, but each session it has waits to resume;
        // where the server names no state, none of its resources is online.
        let stated = live.contains { !$0.state.isEmpty }
        let hibernated = client.connected && mine == nil && !live.isEmpty
            && (stated ? awake.isEmpty : !resources.isEmpty && online == nil)
        let push = !(client.push ?? []).isEmpty
        let named = [
            software,
            online?.client ?? "",
            device,
            push ? String(localized: "Sessions.push", defaultValue: "Push notifications") : "",
            lead?.resource ?? ""
        ]
        let name = named.first { !$0.isEmpty } ?? String(localized: "Sessions.unknownApp", defaultValue: "Unknown app")
        return OwnSession(
            clientID: client.id,
            name: name,
            device: software.isEmpty && (online?.client ?? "").isEmpty ? "" : device,
            form: online.map(\.form).flatMap { $0.isEmpty ? nil : $0 } ?? guess.form,
            platform: [client.raw["os"].stringValue, online?.os ?? "", guess.platform].first { !$0.isEmpty } ?? "",
            ip: [lead?.ip ?? "", client.raw["ip"].stringValue, client.lastIp ?? ""].first { !$0.isEmpty } ?? "",
            resource: lead?.resource ?? "",
            connected: client.connected && !hibernated,
            hibernated: hibernated,
            since: live.compactMap { date($0.since) }.min(),
            firstSeen: date(client.firstSeen),
            lastSeen: date(client.lastSeen),
            push: push,
            idleSince: online?.idleSince ?? 0,
            here: mine != nil || me.isThisClient(client.id)
        )
    }

    private static func session(from resource: OwnResource, me: ThisDevice) -> OwnSession {
        let guess = guessPlatform(resource.client)
        return OwnSession(
            clientID: "",
            name: resource.client.isEmpty ? resource.resource : resource.client,
            device: "",
            form: resource.form.isEmpty ? guess.form : resource.form,
            platform: resource.os.isEmpty ? guess.platform : resource.os,
            ip: "",
            resource: resource.resource,
            connected: true,
            hibernated: false,
            since: nil,
            firstSeen: nil,
            lastSeen: nil,
            push: false,
            idleSince: resource.idleSince,
            here: me.isThisResource(resource.resource)
        )
    }

    /// This device first, then the ones in use, then the most recently idle,
    /// then by last use, then by name.
    private static func onlineOrder(_ lhs: OwnSession, _ rhs: OwnSession) -> Bool {
        if lhs.here != rhs.here { return lhs.here }
        if (lhs.idleSince > 0) != (rhs.idleSince > 0) { return rhs.idleSince > 0 }
        if lhs.idleSince != rhs.idleSince { return lhs.idleSince > rhs.idleSince }
        if lhs.lastSeen != rhs.lastSeen { return (lhs.lastSeen ?? .distantPast) > (rhs.lastSeen ?? .distantPast) }
        return byName(lhs, rhs)
    }

    /// The most recently used first.
    private static func seenOrder(_ lhs: OwnSession, _ rhs: OwnSession) -> Bool {
        if lhs.lastSeen != rhs.lastSeen { return (lhs.lastSeen ?? .distantPast) > (rhs.lastSeen ?? .distantPast) }
        return byName(lhs, rhs)
    }

    private static func byName(_ lhs: OwnSession, _ rhs: OwnSession) -> Bool {
        let order = lhs.name.localizedCompare(rhs.name)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }
}
