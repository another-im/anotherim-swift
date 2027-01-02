import Combine
import Foundation

/// The 1:1 chat header's line under the name (anotherim-js views/chat-view.ts
/// `#peerLine`, state/peer-presence.ts): the peer's one status (their mood,
/// else a device's status), else their last seen, else the state alone, as
/// `PersonLine` words it; "typing" while they type (XEP-0085), the presence
/// line again once they stop. A chat state of `active`, `inactive` or `gone`
/// is never words of its own: `active` (or typing) within the last five
/// minutes makes them online (state/typing.ts `engaged`), `inactive` and
/// `gone` end that.
///
/// Read from the chat row (`presence`, `status` and `idle_since`, which
/// tacky re-emits when any moves), `status get` and `presence get` when the
/// chat opens, `status <Changed>`, and `presence get` again at each
/// `presence <Changed>` for the peer. In the chat with ourselves it is our
/// own line (chat-view.ts `#ownLine`): our status, else Online -- never a
/// last seen, this device being in the chat -- and Not available while the
/// account is not connected.
///
/// Whether the peer is behind a gateway is asked of their server only once
/// we receive their presence (subscription `to` or `both`): a stranger's
/// chat, opened to block them, tells their server nothing.
@MainActor
final class ChatPeerPresence: ObservableObject {
    @Published private(set) var line: PersonLine
    /// The peer is typing: the header says so in place of the line.
    @Published private(set) var isTyping = false

    let acc: String
    let jid: String
    let isSelf: Bool
    /// The clock, for the tests.
    var now: () -> Date = Date.init

    private var show = "offline"
    /// The one status, emoji and text as one line (the row's `status`, `status get`).
    private var oneStatus = ""
    /// The best device's own <status/> (`presence get`), for a backend without the status module.
    private var deviceStatus = ""
    private var idleSince: Int64 = 0
    /// When the peer last said `active`, `composing` or `paused`; nil after `inactive` or `gone`.
    private var focusedAt: Date?
    /// We receive their presence (subscription `to` or `both`).
    private var subscribed = false
    /// A `paused` or `active` letting "typing" go after `typingLinger`.
    private var lingerTask: Task<Void, Never>?
    private var connected = false
    private var api: TackyAPI?
    private var clockTask: Task<Void, Never>?

    /// How long a `paused` or `active` keeps the peer typing (web's
    /// state/typing.ts `LINGER_MS`): a client that pauses after a few
    /// seconds' rest, or a second device of theirs saying `active`, no
    /// longer makes the line blink.
    var typingLinger: Duration = .seconds(3)

    init(acc: String, jid: String, isSelf: Bool, entry: ChatEntry?) {
        self.acc = acc
        self.jid = jid.lowercased()
        self.isSelf = isSelf
        line = PersonLine.make(show: "offline", status: "", idleSince: 0)
        if let entry {
            take(entry)
            subscribed = Self.receivesPresence(entry.subscription)
        }
        redraw()
    }

    deinit {
        clockTask?.cancel()
        lingerTask?.cancel()
    }

    /// What the header shows: typing, else the line.
    var subtitle: String {
        isTyping ? String(localized: .chatStatusComposing) : line.text
    }

    // MARK: Lifecycle

    /// Ask what the row may not say yet, and keep the relative words fresh:
    /// "Last seen 3 minutes ago" moves, and so does an `active` that is five
    /// minutes old (chat-view.ts's minute check).
    func start(api: TackyAPI, connected: Bool) {
        self.api = api
        self.connected = connected
        redraw()
        Task { await readStatus() }
        Task { await readPresence() }
        Task { await readGateway() }
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                self?.redraw()
            }
        }
    }

    func stop() {
        clockTask?.cancel()
        clockTask = nil
        lingerTask?.cancel()
        lingerTask = nil
        isTyping = false
    }

    /// Whether we receive their presence, for a page that knows the roster
    /// item rather than the chat row (the contact page). Only then is their
    /// server asked whether it is a gateway.
    func setSubscribed(_ value: Bool) {
        guard value != subscribed else { return }
        subscribed = value
        if value, gateway == nil, api != nil {
            Task { await readGateway() }
        }
    }

    func setConnected(_ value: Bool) {
        guard value != connected else { return }
        connected = value
        redraw()
        if value {
            Task { await readStatus() }
            Task { await readPresence() }
        }
    }

    // MARK: Inputs

    /// The presence events a chat's model queues for this line: the peer's
    /// presence (bare or full JID) and the account's clearing of every one,
    /// our own presence in the chat with ourselves, and the one status of
    /// the peer or of ourselves.
    nonisolated static func wants(_ event: XMPPEvent, chatJID: String) -> Bool {
        let bare = { (jid: String) in jid.split(separator: "/").first.map(String.init)?.lowercased() ?? "" }
        switch event.kind {
        case .presenceChanged(let jid):
            return jid.isEmpty || bare(jid) == chatJID.lowercased()

        case .presenceOwn:
            return bare(chatJID) == event.account?.rawValue.lowercased()

        case .statusChanged(let status):
            let whose = bare(status.jid ?? "")
            return whose == chatJID.lowercased() || whose == event.account?.rawValue.lowercased()

        default:
            return false
        }
    }

    /// The events `wants` let through.
    func handle(_ event: XMPPEvent) {
        switch event.kind {
        case .presenceChanged(let jid):
            presenceChanged(jid: jid, action: event.raw.args["action"].stringValue)

        case .presenceOwn(let own):
            apply(own)

        case .statusChanged(let status):
            apply(status)

        default:
            break
        }
    }

    /// The chat row as the list has it now.
    func apply(_ row: ChatEntry) {
        take(row)
        redraw()
        setSubscribed(Self.receivesPresence(row.subscription))
    }

    /// `status <Changed>`: the peer's (or, in the chat with ourselves, our) one status.
    func apply(_ event: TackyTypes.StatusChangedEvent) {
        guard (event.jid ?? "").lowercased() == (isSelf ? acc.lowercased() : jid) else { return }
        oneStatus = Self.joined(emoji: event.emoji ?? "", text: event.text ?? "")
        redraw()
    }

    /// `presence <Changed>`: the peer's (`jid` theirs, bare or full), or every
    /// presence of the account gone (`action: clear`).
    func presenceChanged(jid changed: String, action: String) {
        guard !isSelf else { return }
        if action == "clear" {
            // The session's presence is gone, not their mood (peer-presence.ts).
            show = "offline"
            deviceStatus = ""
            idleSince = 0
            redraw()
            return
        }
        let bare = changed.split(separator: "/").first.map(String.init)?.lowercased() ?? ""
        guard bare == jid else { return }
        Task { await readPresence() }
    }

    /// `presence <Own>`: our show, for the chat with ourselves.
    func apply(_ event: TackyTypes.PresenceOwnEvent) {
        guard isSelf, let value = event.show else { return }
        show = value.isEmpty ? "available" : value
        redraw()
    }

    /// The peer's XEP-0085 chat state: `paused` and `active` let "typing"
    /// go only after `typingLinger`, a `composing` within it keeping it;
    /// `inactive` and `gone` at once.
    func chatState(_ state: String) {
        lingerTask?.cancel()
        lingerTask = nil
        switch state {
        case "composing":
            focusedAt = now()
            isTyping = true

        case "active", "paused":
            focusedAt = now()
            if isTyping { lingerTyping() }

        default:
            focusedAt = nil
            isTyping = false
        }
        redraw()
    }

    /// A `composing` with nothing after it, or their message come: typing
    /// ends at once.
    func typingLapsed() {
        lingerTask?.cancel()
        lingerTask = nil
        isTyping = false
        redraw()
    }

    private func lingerTyping() {
        let linger = typingLinger
        lingerTask = Task { [weak self] in
            try? await Task.sleep(for: linger)
            guard !Task.isCancelled, let self else { return }
            lingerTask = nil
            isTyping = false
        }
    }

    // MARK: Reading

    private func take(_ row: ChatEntry) {
        guard !isSelf else { return }
        show = row.raw["presence"].stringValue
        oneStatus = row.raw["status"].stringValue
        idleSince = row.raw["idle_since"].int64Value
    }

    private func readStatus() async {
        guard let api, let one = try? await api.statusGet(acc, jid: isSelf ? acc : jid) else { return }
        // A backend without the module answers nothing to read: the row's stands.
        guard one.raw.object != nil else { return }
        oneStatus = Self.joined(emoji: one.emoji, text: one.text)
        redraw()
    }

    private func readPresence() async {
        guard let api else { return }
        if isSelf {
            // Our show as we chose it (`presence own`); `status` is our one status's.
            if let own = try? await api.presenceOwn(acc), let value = own["show"].string {
                show = value.isEmpty ? "available" : value
                redraw()
            }
            return
        }
        // Nothing to read (a backend without the module): the row's stands.
        guard let best = try? await api.presenceGet(acc, jid: jid), !best.raw.isNull else { return }
        if best.isOnline {
            show = best.show
            deviceStatus = best.status
            idleSince = best.idleSince
        } else {
            show = "offline"
            deviceStatus = ""
        }
        redraw()
    }

    // MARK: Gateways

    /// Whether the peer is behind a gateway (`behind`) or is one (`itself`), once known.
    private var gateway: (behind: Bool, itself: Bool)?

    private func readGateway() async {
        guard !isSelf, subscribed, let api, let kind = await GatewayDomains.shared.kind(of: jid, acc: acc, api: api) else { return }
        gateway = kind
        redraw()
    }

    private static func receivesPresence(_ subscription: String) -> Bool {
        subscription == "to" || subscription == "both"
    }

    private func readLastActivity() {
        guard let api else { return }
        Task {
            if await LastActivityCache.shared.ask(acc: acc, jid: jid, api: api) { redraw() }
        }
    }

    // MARK: Drawing

    private func redraw() {
        let now = now()
        let engaged = focusedAt.map { now.timeIntervalSince($0) < PersonLine.activeInterval } ?? false
        let next: PersonLine
        if isSelf {
            let own = connected ? (show == "offline" ? "available" : show) : "offline"
            let engagedHere = connected && (own == "available" || own == "chat")
            next = PersonLine.make(show: own, status: oneStatus, idleSince: 0, now: now, engaged: engagedHere)
        } else {
            let status = oneStatus.isEmpty ? deviceStatus : oneStatus
            var gone: PersonLine.Gateway?
            if !engaged, let gateway {
                let seen = LastActivityCache.shared.seen(acc: acc, jid: jid, now: now)
                gone = PersonLine.gatewaySeen(
                    show: show, status: status, idleSince: idleSince,
                    behindGateway: gateway.behind, isGateway: gateway.itself,
                    lastActivity: seen.date, now: now
                )
                if seen.stale, gateway.behind, show != "available", show != "chat" { readLastActivity() }
            }
            next = PersonLine.make(show: show, status: status, idleSince: idleSince, now: now, engaged: engaged, gateway: gone)
        }
        if next != line { line = next }
    }

    /// The line as it travels: the emoji, a space, the text (one-status.ts `joinStatus`).
    static func joined(emoji: String, text: String) -> String {
        "\(emoji.trimmingCharacters(in: .whitespaces)) \(text.trimmingCharacters(in: .whitespaces))"
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Which domains are gateways (anotherim-js state/gateway-chat.ts): a
/// contact's domain other than our server's that the server lists as a
/// gateway (`search services`, the domain's disco walk libtacky already
/// made), else -- a domain the server does not list -- whose disco#info
/// has a `gateway` identity, asked once per domain per session. A chat and
/// the contact page asking at once share the one question.
@MainActor
final class GatewayDomains {
    static let shared = GatewayDomains()
    /// a domain turned out to be a gateway
    let learned = PassthroughSubject<Void, Never>()

    /// What a domain turned out to be: a gateway of this identity type
    /// ("" when it names none), or nil for no gateway.
    private var known: [String: String?] = [:]
    private var asking: [String: Task<String??, Never>] = [:]
    /// The account's server's services by JID: each one's gateway type.
    private var listed: [String: [String: String?]] = [:]

    /// `behind`: the JID's domain is a gateway; `itself`: the JID is one.
    /// Nil while not known, or for a JID on our own server.
    func kind(of jid: String, acc: String, api: TackyAPI) async -> (behind: Bool, itself: Bool)? {
        guard let place = Self.place(of: jid, acc: acc), let type = await type(of: place, acc: acc, api: api) else { return nil }
        let isGateway = type != nil
        return place.hasLocalpart ? (isGateway, false) : (false, isGateway)
    }

    /// The network a contact or a room lives on (ChatNetwork.swift): nil on
    /// XMPP itself, for the gateway's own JID, and while the gateway is not
    /// known; `.bridge` for one that names no type.
    func network(of jid: String, acc: String, api: TackyAPI) async -> ChatNetwork? {
        guard let place = Self.place(of: jid, acc: acc), place.hasLocalpart,
              let type = await type(of: place, acc: acc, api: api)
        else { return nil }
        return Self.network(type)
    }

    /// The network of the gateway a contact is behind, `.bridge` for one that names none; nil for no gateway and
    /// while not known.
    func gateway(of jid: String, acc: String, api: TackyAPI) async -> ChatNetwork? {
        guard let place = Self.place(of: jid, acc: acc), place.hasLocalpart,
              let answer = await type(of: place, acc: acc, api: api), let gatewayType = answer
        else { return nil }
        return ChatNetwork(gatewayType: gatewayType)
    }

    /// The same from what is known already, nothing asked.
    func knownNetwork(of jid: String, acc: String) -> ChatNetwork? {
        guard let place = Self.place(of: jid, acc: acc), place.hasLocalpart, let type = known[place.key] else { return nil }
        return Self.network(type)
    }

    /// The network of the gateway at `domain`, nil within for none; the outer nil while not known.
    func knownGateway(_ domain: String, acc: String) -> ChatNetwork?? {
        guard let place = Self.place(of: domain, acc: acc), let type = known[place.key] else { return nil }
        return .some(Self.network(type))
    }

    private static func network(_ type: String?) -> ChatNetwork? {
        type.map(ChatNetwork.init(gatewayType:))
    }

    private struct Place {
        let key: String
        let domain: String
        let hasLocalpart: Bool
    }

    private static func place(of jid: String, acc: String) -> Place? {
        let bare = (jid.split(separator: "/").first.map(String.init) ?? jid).lowercased()
        let parts = bare.split(separator: "@", maxSplits: 1).map(String.init)
        let domain = parts.count == 2 ? parts[1] : bare
        let ownDomain = acc.split(separator: "@").last.map(String.init)?.lowercased() ?? ""
        guard !domain.isEmpty, domain != ownDomain, bare != acc.lowercased() else { return nil }
        return Place(key: "\(acc)\n\(domain)", domain: domain, hasLocalpart: parts.count == 2)
    }

    /// The domain's gateway type, asked once; the outer nil is no answer
    /// (offline, refused), asked again next time.
    private func type(of place: Place, acc: String, api: TackyAPI) async -> String?? {
        if let answer = known[place.key] { return answer }
        let domain = place.domain
        let task = asking[place.key] ?? Task { await self.ask(domain, acc: acc, api: api) }
        asking[place.key] = task
        let answer = await task.value
        asking[place.key] = nil
        guard let answer else { return nil }
        if known.updateValue(answer, forKey: place.key) == nil, answer != nil { learned.send() }
        return answer
    }

    private func ask(_ domain: String, acc: String, api: TackyAPI) async -> String?? {
        if listed[acc] == nil, let services = try? await api.searchServices(acc) {
            listed[acc] = Dictionary(services.map { service in
                let identity = service.identities.first { $0.category == "gateway" }
                return (service.jid.lowercased(), identity?.type ?? (service.category == "gateway" ? service.type : nil))
            }) { first, _ in first }
        }
        if let type = listed[acc]?[domain] {
            return .some(type)
        }
        guard let info = try? await api.discoInfo(acc, jid: domain) else { return nil }
        let identity = info.identities.first { $0["category"]?.stringValue == "gateway" }
        return .some(identity.map { $0["type"]?.stringValue ?? "" })
    }
}

/// When a gateway's contact was last online, from XEP-0012 (`roster
/// last_activity`; last-activity.ts): asked once per contact per ten
/// minutes, and only for a contact behind a gateway -- a plain contact's
/// server rarely keeps the time and the question would tell it we looked.
@MainActor
final class LastActivityCache {
    static let shared = LastActivityCache()
    static let reask: TimeInterval = 10 * 60

    private var known: [String: (at: Date, seen: Date?)] = [:]
    private var asking: Set<String> = []

    /// What is known, and whether it is time to ask again.
    func seen(acc: String, jid: String, now: Date) -> (date: Date?, stale: Bool) {
        let key = "\(acc)\n\(jid)"
        let entry = known[key]
        let stale = !asking.contains(key) && (entry.map { now.timeIntervalSince($0.at) > Self.reask } ?? true)
        return (entry?.seen, stale)
    }

    /// Ask; true when the answer is in (a refusal is remembered as nothing known).
    func ask(acc: String, jid: String, api: TackyAPI) async -> Bool {
        let key = "\(acc)\n\(jid)"
        guard !asking.contains(key) else { return false }
        asking.insert(key)
        defer { asking.remove(key) }
        let answer = try? await api.rosterLastActivity(acc, jid: jid)
        let seconds = answer?.seconds ?? 0
        known[key] = (Date(), seconds > 0 ? Date().addingTimeInterval(-TimeInterval(seconds)) : nil)
        return seconds > 0
    }
}
