import Foundation

/// One contact (porting guide D1): who the roster says they are, what they
/// say of themselves (`nick get`, the public vCard), what the two of you
/// share (`subscription`/`ask`), where they are online (`presence get` and
/// `presence resources`), and whether they are blocked.
@MainActor
final class ContactInfoViewModel: ObservableObject {
    @Published private(set) var rosterItem: RosterContactSnapshot?
    @Published private(set) var vCard: VCardSnapshot?
    @Published private(set) var nickName: String?
    @Published private(set) var presence: PresenceContactSnapshot?
    /// Their one status, emoji and text (`status get`: their XEP-0107 mood,
    /// else a device's status), which stands while they are offline too.
    @Published private(set) var oneStatus = ""
    /// When they were last online, from their server (XEP-0012); `nil` when not known.
    @Published private(set) var lastSeen: Date?
    @Published private(set) var isBlocked = false
    @Published private(set) var blockingSupported = false
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published var rosterName = ""
    @Published private(set) var isWorking = false
    @Published private(set) var didRemoveContact = false
    @Published private(set) var hasIncomingRequest = false
    @Published var errorMessage: String?

    let owner: BareJID
    let peerJID: BareJID

    private let appEnv: AppEnvironment
    private var savedRosterName = ""
    private var eventsTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var vCardFetched = false
    private var lastSeenAsked = false

    init(
        appEnv: AppEnvironment,
        owner: BareJID,
        peerJID: BareJID,
        initialItem: RosterContactSnapshot? = nil
    ) {
        self.appEnv = appEnv
        self.owner = owner
        self.peerJID = peerJID
        rosterItem = initialItem
        rosterName = initialItem?.name ?? ""
        savedRosterName = initialItem?.name ?? ""
    }

    deinit {
        eventsTask?.cancel()
    }

    // MARK: - What the screen reads

    var displayName: String {
        normalized(rosterItem?.name)
            ?? normalized(nickName)
            ?? normalized(vCard?.fullName)
            ?? normalized(vCard?.nickname)
            ?? peerJID.localpart
            ?? peerJID.rawValue
    }

    /// What they say of themselves, when it differs from the name shown.
    var selfDescribedName: String? {
        let own = normalized(vCard?.fullName) ?? normalized(nickName) ?? normalized(vCard?.nickname)
        guard let own, own != displayName else { return nil }
        return own
    }

    var isSelf: Bool {
        peerJID == owner
    }

    var isInRoster: Bool {
        rosterItem != nil
    }

    var canEditRoster: Bool {
        rosterItem != nil && connection.permitsOnlineActions
    }

    var canWrite: Bool {
        connection.permitsOnlineActions && !isWorking
    }

    var supportsOMEMO: Bool {
        peerJID.localpart != nil
    }

    var canCall: Bool {
        !isSelf
            && peerJID.localpart != nil
            && connection.permitsOnlineActions
            && !isBlocked
    }

    var canSaveRosterName: Bool {
        canEditRoster && normalized(rosterName) != normalized(savedRosterName)
    }

    var receivesPresence: Bool {
        rosterItem?.subscription == .to || rosterItem?.subscription == .both
    }

    var sharesPresence: Bool {
        rosterItem?.subscription == .from || rosterItem?.subscription == .both
    }

    var hasOutgoingRequest: Bool {
        rosterItem?.ask == .subscribe
    }

    /// "Send contact request" / "Ask to see their status" is offered while
    /// neither granted nor asked (D1).
    var canRequestSubscription: Bool {
        !isSelf && !receivesPresence && !hasOutgoingRequest
    }

    /// The sharing note of `ContactDetailsPage.qml`.
    var sharingNote: String {
        switch rosterItem?.subscription ?? .none {
        case .both:
            return String(localized: "ContactInfo.sharing.both", defaultValue: "You can each see the other's status.")

        case .to:
            return String(localized: "ContactInfo.sharing.to", defaultValue: "You see their status. They cannot see yours.")

        case .from:
            return String(localized: "ContactInfo.sharing.from", defaultValue: "They see your status. You cannot see theirs.")

        case .none:
            if hasOutgoingRequest {
                return String(localized: "ContactInfo.sharing.asked", defaultValue: "Waiting for them to approve your request.")
            }
            return String(localized: "ContactInfo.sharing.none", defaultValue: "Neither of you can see the other's status.")
        }
    }

    var resources: [PresenceResourceSnapshot] {
        presence?.resources.sorted { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority > rhs.priority
            }
            return lhs.resource.localizedCaseInsensitiveCompare(rhs.resource) == .orderedAscending
        } ?? []
    }

    var presenceTitle: String {
        guard let presence, presence.isAvailable else {
            guard let lastSeen else { return String(localized: .contactsPresenceOffline) }
            return String(localized: "ContactInfo.lastSeen", defaultValue: "Last seen \(Self.seenText(lastSeen))")
        }
        return presenceTitle(presence.show)
    }

    /// "3 hours ago" within a day, the date and time after.
    static func seenText(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 24 * 3600 {
            return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Their one status (the web's contact page reads it first), else the best device's.
    var presenceStatus: String? {
        if let one = normalized(oneStatus) { return one }
        guard let presence, presence.isAvailable else { return nil }
        return normalized(presence.status)
    }

    func presenceTitle(_ show: PresenceShow) -> String {
        switch show {
        case .available:
            return String(localized: .contactsPresenceOnline)

        case .chat:
            return String(localized: .contactInfoPresenceChat)

        case .away:
            return String(localized: .contactInfoPresenceAway)

        case .extendedAway:
            return String(localized: .contactInfoPresenceExtendedAway)

        case .doNotDisturb:
            return String(localized: .contactInfoPresenceDoNotDisturb)
        }
    }

    // MARK: - Lifecycle

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reload(runtime: runtime)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    // MARK: - Writes (notifies; the events confirm)

    func saveRosterName() async {
        guard rosterItem != nil else { return }
        let value = normalized(rosterName) ?? ""
        let succeeded = await perform { runtime in
            await runtime.api.rosterRename(self.owner.rawValue, jid: self.peerJID.rawValue, name: value)
        }
        if succeeded {
            rosterName = value
            savedRosterName = value
            if let item = rosterItem {
                rosterItem = RosterContactSnapshot(
                    jid: item.jid,
                    name: value.isEmpty ? nil : value,
                    subscription: item.subscription,
                    ask: item.ask,
                    approved: item.approved,
                    groups: item.groups
                )
            }
        }
    }

    func removeContact() async {
        guard rosterItem != nil else { return }
        let succeeded = await perform { runtime in
            await runtime.api.rosterRemove(self.owner.rawValue, jid: self.peerJID.rawValue)
        }
        if succeeded {
            didRemoveContact = true
        }
    }

    /// Add them (when not in the roster) and ask for their presence.
    func requestSubscription() async {
        let name = normalized(rosterItem?.name)
        _ = await perform { runtime in
            await runtime.api.rosterAdd(self.owner.rawValue, jid: self.peerJID.rawValue, name: name)
        }
    }

    func approveSubscription() async {
        let name: String? = rosterItem == nil
            ? (normalized(nickName) ?? normalized(vCard?.fullName) ?? normalized(vCard?.nickname))
            : nil
        let succeeded = await perform { runtime in
            await runtime.api.rosterApprove(self.owner.rawValue, jid: self.peerJID.rawValue)
            await runtime.api.rosterAdd(self.owner.rawValue, jid: self.peerJID.rawValue, name: name)
            await runtime.forgetSubscriptionRequest(self.peerJID, account: self.owner)
        }
        if succeeded {
            hasIncomingRequest = false
        }
    }

    /// Decline their request, or stop sharing presence: `roster deny`.
    func denySubscription() async {
        let succeeded = await perform { runtime in
            await runtime.api.rosterDeny(self.owner.rawValue, jid: self.peerJID.rawValue)
            await runtime.forgetSubscriptionRequest(self.peerJID, account: self.owner)
        }
        if succeeded {
            hasIncomingRequest = false
        }
    }

    func block() async {
        guard !isSelf else { return }
        let succeeded = await perform { runtime in
            try await runtime.api.block(self.owner.rawValue, jids: [self.peerJID.rawValue])
        }
        if succeeded {
            isBlocked = true
        }
    }

    func unblock() async {
        let succeeded = await perform { runtime in
            try await runtime.api.unblock(self.owner.rawValue, jids: [self.peerJID.rawValue])
        }
        if succeeded {
            isBlocked = false
        }
    }
}

private extension ContactInfoViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { @MainActor [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                await self.handle(event, runtime: runtime)
            }
        }
    }

    func reload(runtime: XMPPRuntime) async {
        loadGeneration &+= 1
        let generation = loadGeneration
        connection = await runtime.state(for: owner)
        // A request said before this screen opened (BUG_84).
        let request = await runtime.subscriptionRequests(for: owner)[peerJID]
        if generation == loadGeneration {
            hasIncomingRequest = request != nil
        }

        await reloadRoster(runtime: runtime, generation: generation)
        await reloadNick(runtime: runtime, generation: generation)
        await reloadPresence(runtime: runtime, generation: generation)
        await reloadBlocking(runtime: runtime, generation: generation)
        await fetchVCardIfNeeded(runtime: runtime, generation: generation)
    }

    func reloadRoster(runtime: XMPPRuntime, generation: UInt64) async {
        guard let rows = try? await runtime.api.rosterGet(owner.rawValue), generation == loadGeneration else { return }
        applyRoster(RosterSnapshot(rows))
        // Approved elsewhere (another device): they see our presence now.
        if sharesPresence, hasIncomingRequest {
            hasIncomingRequest = false
            await runtime.forgetSubscriptionRequest(peerJID, account: owner)
        }
    }

    func reloadNick(runtime: XMPPRuntime, generation: UInt64) async {
        let nick = try? await runtime.api.nickGet(owner.rawValue, jid: peerJID.rawValue)
        guard generation == loadGeneration else { return }
        nickName = normalized(nick)
        syncRosterNameIfPristine()
    }

    func reloadPresence(runtime: XMPPRuntime, generation: UInt64) async {
        if let one = try? await runtime.api.statusGet(owner.rawValue, jid: peerJID.rawValue), one.raw.object != nil,
           generation == loadGeneration
        {
            oneStatus = ChatPeerPresence.joined(emoji: one.emoji, text: one.text)
        }
        guard let best = try? await runtime.api.presenceGet(owner.rawValue, jid: peerJID.rawValue) else { return }
        var resources: [String: TackyPresence] = [:]
        if best.isOnline {
            resources = (try? await runtime.api.presenceResources(owner.rawValue, jid: peerJID.rawValue)) ?? [:]
        }
        guard generation == loadGeneration else { return }
        presence = best.isOnline
            ? Self.makePresence(jid: peerJID, best: best, resources: resources)
            : PresenceContactSnapshot.offline(peerJID)
        if !best.isOnline {
            await askLastSeen(runtime: runtime)
        }
    }

    /// XEP-0012 (`roster last_activity`, libtacky 1.1.5), once per screen and
    /// only for a contact whose presence we receive: their server answers
    /// those it shares presence with. A refusal leaves "Offline".
    func askLastSeen(runtime: XMPPRuntime) async {
        guard !lastSeenAsked, receivesPresence, !isSelf else { return }
        lastSeenAsked = true
        guard let answer = try? await runtime.api.rosterLastActivity(owner.rawValue, jid: peerJID.rawValue), answer.seconds > 0 else { return }
        lastSeen = Date().addingTimeInterval(-TimeInterval(answer.seconds))
    }

    func reloadBlocking(runtime: XMPPRuntime, generation: UInt64) async {
        let supported = (try? await runtime.api.blockingSupported(owner.rawValue)) ?? false
        guard generation == loadGeneration else { return }
        blockingSupported = supported
        guard supported else {
            isBlocked = false
            return
        }
        if let list = try? await runtime.api.blockingList(owner.rawValue), generation == loadGeneration {
            applyBlocking(list)
        }
    }

    /// Their public vCard, once; re-asked on `vcard Update`.
    func fetchVCardIfNeeded(runtime: XMPPRuntime, generation: UInt64) async {
        guard !vCardFetched, !isSelf else { return }
        vCardFetched = true
        guard let info = try? await runtime.api.vcardFetch(owner.rawValue, jid: peerJID.rawValue) else {
            vCardFetched = false
            return
        }
        guard generation == loadGeneration else { return }
        vCard = VCardSnapshot(jid: peerJID, info)
        syncRosterNameIfPristine()
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == owner else { return }
        let generation = loadGeneration

        switch event.kind {
        case .connectionState(let state):
            connection = state
            if case .ready = state {
                await reload(runtime: runtime)
            }

        case .authError, .connError, .disconnected:
            connection = await runtime.state(for: owner)

        case .rosterChanged:
            await reloadRoster(runtime: runtime, generation: generation)

        case .rosterSubscribe(let jidText, let type, let nick, _, let preauth):
            guard let jid = try? BareJID(jidText), jid == peerJID else { return }
            switch type {
            case "subscribe":
                guard !preauth else { return }
                hasIncomingRequest = true
                if nickName == nil, let nick = normalized(nick) {
                    nickName = nick
                }

            case "unsubscribe", "unsubscribed":
                hasIncomingRequest = false

            default:
                break
            }

        case .presenceChanged(let jidText):
            if event.raw.args["action"].stringValue == "clear" {
                presence = PresenceContactSnapshot.offline(peerJID)
            } else if jidText.isEmpty || (try? BareJID(Self.bare(jidText))) == peerJID {
                await reloadPresence(runtime: runtime, generation: generation)
            }

        case .statusChanged(let status):
            guard (try? BareJID(status.jid ?? "")) == peerJID else { return }
            oneStatus = ChatPeerPresence.joined(emoji: status.emoji ?? "", text: status.text ?? "")

        case .nickChanged(let jidText):
            guard (try? BareJID(jidText)) == peerJID else { return }
            await reloadNick(runtime: runtime, generation: generation)

        case .vcardUpdate:
            let jidText = event.raw.jid
            if jidText.isEmpty || (try? BareJID(jidText)) == peerJID {
                vCardFetched = false
                await fetchVCardIfNeeded(runtime: runtime, generation: generation)
            }

        case .vcardChanged(let jidText):
            guard (try? BareJID(jidText)) == peerJID else { return }
            vCardFetched = false
            await fetchVCardIfNeeded(runtime: runtime, generation: generation)

        case .blockingChanged(let list):
            blockingSupported = true
            applyBlocking(list)

        case .backendError(let message):
            let module = event.raw.args["module"].stringValue
            if module == "roster" || module == "blocking" {
                errorMessage = message
            }

        default:
            break
        }
    }

    func applyRoster(_ snapshot: RosterSnapshot) {
        let wasPristine = normalized(rosterName) == normalized(savedRosterName)
        rosterItem = snapshot.items.first(where: { $0.jid == peerJID })
        guard wasPristine else { return }
        syncRosterName()
    }

    func applyBlocking(_ list: [String]) {
        isBlocked = list.compactMap { try? BareJID($0) }.contains(peerJID)
    }

    func syncRosterNameIfPristine() {
        guard normalized(rosterName) == normalized(savedRosterName) else { return }
        syncRosterName()
    }

    func syncRosterName() {
        let value = normalized(rosterItem?.name)
            ?? normalized(nickName)
            ?? normalized(vCard?.fullName)
            ?? normalized(vCard?.nickname)
            ?? ""
        rosterName = value
        savedRosterName = value
    }

    /// `presence resources` keys by resource name, not full JID.
    static func makePresence(jid: BareJID, best: TackyPresence, resources: [String: TackyPresence]) -> PresenceContactSnapshot {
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

    static func bare(_ jid: String) -> String {
        guard let slash = jid.firstIndex(of: "/") else { return jid }
        return String(jid[..<slash])
    }

    @discardableResult
    func perform(operation: (XMPPRuntime) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard await runtime.state(for: owner).permitsOnlineActions else {
                throw XMPPError.offline
            }
            try await operation(runtime)
            return true
        } catch {
            errorMessage = XMPPError.from(error).message
            return false
        }
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
