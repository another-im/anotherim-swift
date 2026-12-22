import Foundation

/// One contact (porting guide D1): who the roster says they are, what they
/// say of themselves (`nick get`, the public vCard), what the two of you
/// share (`subscription`/`ask`), where they are online (`presence get` and
/// `presence resources`) and the time it is there (`caps time`), and whether
/// they are blocked or muted. The line under the name is the chat header's
/// (`ChatPeerPresence`), and the OMEMO devices are the keys window's shared
/// model.
@MainActor
final class ContactInfoViewModel: ObservableObject {
    @Published private(set) var rosterItem: RosterContactSnapshot?
    @Published private(set) var card: ContactCard?
    @Published private(set) var nickName: String?
    @Published private(set) var presence: PresenceContactSnapshot?
    /// When they were last online, from their server (XEP-0012); `nil` when not known.
    @Published private(set) var lastSeen: Date?
    /// Their devices online, the one used last first; set by the sharing extension too.
    @Published var devices: [ContactDevice] = []
    /// The time where they are (XEP-0202); nil until a device of theirs told it.
    @Published var localTime: ContactLocalTime?
    @Published private(set) var isBlocked = false
    @Published private(set) var isMuted = false
    @Published private(set) var blockingSupported = false
    @Published private(set) var connection: XMPPConnectionState = .stopped
    /// Their chat's row, for whether they can take a call; nil with no chat.
    @Published private(set) var chatRow: ChatEntry?
    @Published var rosterName = ""
    @Published private(set) var isWorking = false
    @Published private(set) var didRemoveContact = false
    @Published private(set) var hasIncomingRequest = false
    /// The line their open request carried (RFC 6121 <status/>), "" for none.
    @Published private(set) var requestLine = ""
    @Published var errorMessage: String?

    let owner: BareJID
    let peerJID: BareJID
    /// The line under the name, worded as the chat header words it.
    let peerPresence: ChatPeerPresence
    /// Their OMEMO devices; nil for a JID with no localpart (a server, a gateway).
    let omemo: OMEMODevicesModel?

    private let appEnv: AppEnvironment
    private var savedRosterName = ""
    private var eventsTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var vCardFetched = false
    private var lastSeenAsked = false
    /// The local time was asked of their devices this connection.
    var localTimeAsked = false

    init(
        appEnv: AppEnvironment,
        owner: BareJID,
        peerJID: BareJID,
        initialItem: RosterContactSnapshot? = nil
    ) {
        self.appEnv = appEnv
        self.owner = owner
        self.peerJID = peerJID
        peerPresence = ChatPeerPresence(acc: owner.rawValue, jid: peerJID.rawValue, isSelf: peerJID == owner, entry: nil)
        omemo = peerJID.localpart == nil ? nil : OMEMODevicesModel.shared(env: appEnv, owner: owner, peer: peerJID)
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
            ?? normalized(card?.fullName)
            ?? normalized(card?.nickname)
            ?? peerJID.localpart
            ?? peerJID.rawValue
    }

    /// The facts under the header: what their card says.
    var profileFields: [ContactProfileField] {
        ContactProfileField.fields(card: card, nick: nickName, shownName: displayName)
    }

    /// The account the contact is on, said only when there is more than one.
    var showsAccount: Bool {
        appEnv.accounts.count > 1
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

    /// Whether a call rings now, after a question, or not at all, from the chat header's facts.
    var callReach: CallReach {
        peerJID.localpart == nil ? .unreachable : CallReach(chatRow, owner: owner, connected: connection.permitsOnlineActions)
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

    /// The sharing note of `ContactDetailsPage.qml`.
    var sharingNote: String {
        switch rosterItem?.subscription ?? .none {
        case .both:
            return String(localized: "ContactInfo.sharing.both", defaultValue: "You can each see the other's status")

        case .to:
            return String(localized: "ContactInfo.sharing.to", defaultValue: "You see their status. They cannot see yours")

        case .from:
            return String(localized: "ContactInfo.sharing.from", defaultValue: "They see your status. You cannot see theirs")

        case .none:
            if hasOutgoingRequest {
                return String(localized: "ContactInfo.sharing.asked", defaultValue: "Waiting for them to approve your request")
            }
            return String(localized: "ContactInfo.sharing.none", defaultValue: "Neither of you can see the other's status")
        }
    }

    /// The chat header's line, with the last seen the page asked for
    /// (XEP-0012) where the line has only the state to say.
    static func headerLine(_ line: PersonLine, lastSeen: Date?, now: Date = Date()) -> PersonLine {
        guard line.kind == .state, line.tone == "offline", let lastSeen else { return line }
        let ago = max(0, now.timeIntervalSince(lastSeen))
        let text = ago < PersonLine.awayInterval ? PersonLine.seenAgo(ago) : PersonLine.lastSeen(date: lastSeen)
        return PersonLine(kind: .seen, text: text, tone: line.tone)
    }

    // MARK: - Lifecycle

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            peerPresence.start(api: runtime.api, connected: await runtime.state(for: owner).permitsOnlineActions)
            await reload(runtime: runtime)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        peerPresence.stop()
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

    /// Ask for their presence: `roster subscribe` for a contact in the
    /// roster, whose item (name, groups) stays as it is; `roster add` for
    /// one who is not (web's contact-info.ts).
    func requestSubscription() async {
        let inRoster = rosterItem != nil
        _ = await perform { runtime in
            if inRoster {
                await runtime.api.rosterSubscribe(self.owner.rawValue, jid: self.peerJID.rawValue)
            } else {
                await runtime.api.rosterAdd(self.owner.rawValue, jid: self.peerJID.rawValue)
            }
        }
    }

    func approveSubscription() async {
        // One action: approve asks back by itself (ContactsListViewModel.accept).
        let succeeded = await perform { runtime in
            await ContactsListViewModel.accept(runtime.api, owner: self.owner, jid: self.peerJID)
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

    /// The chat's Mute submenu (`chats mute`); the chat row's event confirms it.
    func mute(_ choice: MuteChoice) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.mute(api: api, owner: owner, jid: peerJID.rawValue, choice: choice)
        isMuted = true
    }

    func unmute() async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.unmute(api: api, owner: owner, jid: peerJID.rawValue)
        isMuted = false
    }

    /// The chat's messages off this device (`message clear_history -chat`).
    func clearHistory() async {
        do {
            try await appEnv.api().messageClearHistory(owner.rawValue, chat: peerJID.rawValue)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }
}

extension ContactInfoViewModel {
    /// The kinds `handle` acts on, picked on the runtime: the account's
    /// news about this contact, its connection, roster and block list. A
    /// catch-up's presence of every other contact never wakes the card.
    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, peer: BareJID) -> Bool {
        guard event.account == owner else { return false }
        if ChatPeerPresence.wants(event, chatJID: peer.rawValue) { return true }
        let isPeer = { (jid: String) in (try? BareJID(jid)) == peer }
        switch event.kind {
        case .connectionState, .authError, .connError, .disconnected, .rosterChanged, .blockingChanged, .backendError:
            return true

        case .rosterSubscribe(let jid, _, _, _, _), .nickChanged(let jid), .vcardChanged(let jid):
            return isPeer(jid)

        case .presenceChanged(let jid):
            return event.raw.args["action"].stringValue == "clear" || jid.isEmpty || (try? BareJID(bare(jid))) == peer

        case .vcardUpdate:
            return event.raw.jid.isEmpty || isPeer(event.raw.jid)

        case .chatListItem(let entry):
            return isPeer(entry.bareJID)

        case .chatListRemove(let jid):
            return isPeer(jid)

        default:
            return false
        }
    }
}

private extension ContactInfoViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let owner = owner
        let peer = peerJID
        let events = await runtime.events { ContactInfoViewModel.wants($0, owner: owner, peer: peer) }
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
        // the chat list's row before any read, so the Call tile says what the chat's header says
        let held = appEnv.heldChatRow?(owner, peerJID.rawValue)
        if let held {
            chatRow = held
        }
        connection = await runtime.state(for: owner)
        isMuted = appEnv.isMuted(account: owner, jid: peerJID.rawValue)
        // A request said before this screen opened (BUG_84).
        let request = await runtime.subscriptionRequests(for: owner)[peerJID]
        let line = await runtime.subscriptionRequestLine(peerJID, account: owner)
        if generation == loadGeneration {
            hasIncomingRequest = request != nil
            requestLine = line
        }

        // side by side, so one read left unanswered holds none of the others; the presence after the roster,
        // whose subscription says whether the last seen is asked
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await self.reloadRoster(runtime: runtime, generation: generation)
                await self.reloadPresence(runtime: runtime, generation: generation)
            }
            group.addTask { await self.reloadNick(runtime: runtime, generation: generation) }
            group.addTask { await self.reloadBlocking(runtime: runtime, generation: generation) }
            group.addTask { await self.fetchVCardIfNeeded(runtime: runtime, generation: generation) }
            if held == nil {
                group.addTask { await self.readChatRow(runtime: runtime, generation: generation) }
            }
        }
    }

    /// Their chat's row read once, where the chat list holds none.
    func readChatRow(runtime: XMPPRuntime, generation: UInt64) async {
        guard let rows = try? await runtime.api.chatList(owner.rawValue), generation == loadGeneration else { return }
        chatRow = rows.first { (try? BareJID($0.jid)) == peerJID }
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
        guard let best = try? await runtime.api.presenceGet(owner.rawValue, jid: peerJID.rawValue) else { return }
        var resources: [String: TackyPresence] = [:]
        if best.isOnline {
            resources = (try? await runtime.api.presenceResources(owner.rawValue, jid: peerJID.rawValue)) ?? [:]
        }
        guard generation == loadGeneration else { return }
        presence = best.isOnline
            ? Self.makePresence(jid: peerJID, best: best, resources: resources)
            : PresenceContactSnapshot.offline(peerJID)
        devices = resources.filter { $0.value.isOnline }
            .map { ContactDevice(resource: $0.key, presence: $0.value) }
            .sorted(by: ContactDevice.byUse)
        if best.isOnline {
            forgetLastSeen()
            await askLocalTime(runtime: runtime)
        } else {
            await askLastSeen(runtime: runtime)
        }
    }

    /// XEP-0012 (`roster last_activity`, libtacky 1.1.5), once each time they
    /// are seen offline and only for a contact whose presence we receive:
    /// their server answers those it shares presence with. A refusal leaves
    /// "Offline"; a question that could not go (we are offline, no answer)
    /// is asked again at the next reload.
    func askLastSeen(runtime: XMPPRuntime) async {
        guard !lastSeenAsked, receivesPresence, !isSelf, connection.permitsOnlineActions else { return }
        lastSeenAsked = true
        let answer: TackyTypes.LastActivity
        do {
            answer = try await runtime.api.rosterLastActivity(owner.rawValue, jid: peerJID.rawValue)
        } catch TackyError.backend(_) {
            return
        } catch {
            lastSeenAsked = false
            return
        }
        guard answer.seconds > 0 else { return }
        lastSeen = Date().addingTimeInterval(-TimeInterval(answer.seconds))
    }

    /// Online again (or every presence of the account cleared): the last
    /// seen asked is old, and is asked afresh once they are offline.
    func forgetLastSeen() {
        lastSeenAsked = false
        if lastSeen != nil { lastSeen = nil }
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
        guard let info = try? await runtime.api.vcardCard(owner.rawValue, jid: peerJID.rawValue) else {
            vCardFetched = false
            return
        }
        guard generation == loadGeneration else { return }
        card = ContactCard(info)
        syncRosterNameIfPristine()
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == owner else { return }
        let generation = loadGeneration
        if ChatPeerPresence.wants(event, chatJID: peerJID.rawValue) {
            peerPresence.handle(event)
        }

        switch event.kind {
        case .connectionState(let state):
            connection = state
            peerPresence.setConnected(state.permitsOnlineActions)
            if case .ready = state {
                localTimeAsked = false
                await reload(runtime: runtime)
            }

        case .authError, .connError, .disconnected:
            connection = await runtime.state(for: owner)

        case .rosterChanged:
            await reloadRoster(runtime: runtime, generation: generation)

        case .rosterSubscribe(let jidText, let type, let nick, let status, let preauth):
            guard let jid = try? BareJID(jidText), jid == peerJID else { return }
            switch type {
            case "subscribe":
                guard !preauth else { return }
                hasIncomingRequest = true
                requestLine = status.trimmingCharacters(in: .whitespacesAndNewlines)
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
                devices = []
                forgetLastSeen()
            } else if jidText.isEmpty || (try? BareJID(Self.bare(jidText))) == peerJID {
                await reloadPresence(runtime: runtime, generation: generation)
            }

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

        case .chatListItem(let entry):
            guard (try? BareJID(entry.bareJID)) == peerJID else { return }
            chatRow = entry
            isMuted = entry.isMuted()
            // The row's presence, status and idle time, as the chat's header takes them.
            peerPresence.apply(entry)

        case .chatListRemove(let jid):
            guard (try? BareJID(jid)) == peerJID else { return }
            chatRow = nil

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
        peerPresence.setSubscribed(receivesPresence)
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
            ?? normalized(card?.fullName)
            ?? normalized(card?.nickname)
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

    nonisolated static func bare(_ jid: String) -> String {
        guard let slash = jid.firstIndex(of: "/") else { return jid }
        return String(jid[..<slash])
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}

extension ContactInfoViewModel {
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
}
