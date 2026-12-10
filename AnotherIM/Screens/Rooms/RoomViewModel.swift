import Combine
import Foundation

// swiftlint:disable file_length

/// What a room's model needs from the app, injected so the model runs (and
/// is tested) over any runtime: the app builds it from `AppEnvironment`
/// (`RoomViewModel+App.swift`), the tests from a fake transport.
struct RoomEnvironment {
    let api: @MainActor () -> TackyAPI?
    let runtime: @MainActor () -> XMPPRuntime?
    /// The call model, asked whether another call holds the line.
    let audio: @MainActor () -> GroupCallAudio?
    let log: @MainActor (_ operation: String, _ owner: BareJID, _ room: BareJID, _ error: any Error) -> Void
    /// The rooms that ended this session, app-wide: a room destroyed while
    /// its chat was closed is still not offered a Join.
    var destroyedRooms: @MainActor () -> DestroyedRooms? = { nil }
}

/// What a group call needs to know of the calls on the device: a live 1:1
/// call holds the audio session, so a group call is refused meanwhile. The
/// group call's own session follows its `groupcall` events (`CallsModel`).
@MainActor
protocol GroupCallAudio: AnyObject {
    var hasLiveOneToOneCall: Bool { get }
}

/// One open group chat: the `RoomState` folded from the backend's events,
/// and the room's actions through `RoomService` (GROUPCHATS-SPEC.md §2, §3).
/// The chat screen, the group info page, the member list and the settings
/// share one instance; none of them touches the history rows.
@MainActor
final class RoomViewModel: ObservableObject {
    /// The room as the events left it, always current for the model's own
    /// reads. Published by hand (`set`): a burst of other people's presences
    /// lands as one redraw, not one per presence (`publishWait`).
    private(set) var state: RoomState {
        didSet {
            jidNames = nil
            if state.occupants != oldValue.occupants || state.members != oldValue.members { mentions = nil }
        }
    }
    /// Ticks while someone is typing, so a stale `composing` falls away.
    @Published private(set) var now = Date()
    @Published private(set) var isOnline = false
    @Published private(set) var entry: ChatEntry?
    @Published private(set) var subscribers: [TackyTypes.MucSubscriber]?
    @Published private(set) var mucsubSupported = false
    @Published private(set) var captcha: TackyTypes.CaptchaChallengeEvent?
    /// The CAPTCHA's sheet was put away unanswered: the join still waits,
    /// and the gate offers Verify… to bring it back (anotherim-js
    /// views/room-gate.ts) instead of the swipe cancelling the join.
    @Published private(set) var isCaptchaHidden = false
    @Published private(set) var isWorking = false
    @Published private(set) var didForget = false
    /// A refusal, in the server's words; the screen shows it once and clears it.
    @Published var lastError: String?
    /// A one-time line for a toast (a decline, a subject change, a call problem).
    @Published var toast: String?
    /// The questions before a call goes unencrypted; nil to dismiss (RoomViewModel+Calls.swift).
    @Published var clearCallAsk: ClearCallAsk?
    @Published var clearLegAsk: String?

    let owner: BareJID
    let room: BareJID
    let authors: RoomAuthorsModel

    private let environment: RoomEnvironment
    private var eventsTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var startCount = 0
    private var lastNoticeID = 0
    /// Events held while `reload` reads the room; `nil` when not reloading.
    private var buffered: [XMPPEvent]?
    /// How often a `composing` is checked for staleness.
    var typingTick: Duration = .seconds(5)
    /// A held flush (`flushSoon`), and when the last one landed.
    private var publishTask: Task<Void, Never>?
    private var lastHeldPublish: ContinuousClock.Instant?
    /// What the held flush does: draw `state`, and work out the authors'
    /// real JIDs and the newcomers' colours.
    private var holdsPublish = false
    private var holdsAuthors = false
    /// bare JID → nick for `displayName(ofJID:)`, worked out when first
    /// asked after a change: the readers' names ask per marker.
    private var jidNames: [String: String]?
    /// the `@` autocomplete's candidates and their nicks, worked out when first asked after the occupants or the
    /// members change: the composer asks per keystroke and the history per row with an `@`
    private var mentions: (candidates: [MentionCandidate], nicks: [String])?
    private struct SectionsKey: Hashable {
        let query: String
        let blocked: Set<String>
    }

    /// The member list's sections per query and block list, worked out
    /// once per drawn state: the members page, the card and the info page
    /// each ask on every redraw (`memberSections(query:blocked:)`). Cleared
    /// when the state is drawn, not when it changes, so an authors' change
    /// mid-burst redraws the page from the list it holds.
    private var sectionsCache: [SectionsKey: [RoomPresentation.MemberGroup]] = [:]
    /// How many times the sections were worked out rather than reused.
    private(set) var sectionBuilds = 0
    /// The nicks whose colours were asked for, so a presence asks for the newcomers' alone.
    private var colorsAsked = Set<String>()
    /// When a list that failed to load (`RoomState.Stale`) may be read
    /// again, and how long the next failure waits: a room refusing it is
    /// not asked again on every presence.
    private var staleRetry: [RoomState.Stale: (notBefore: ContinuousClock.Instant, wait: Duration)] = [:]

    init(environment: RoomEnvironment, owner: BareJID, room: BareJID, entry: ChatEntry? = nil) {
        self.environment = environment
        self.owner = owner
        self.room = room
        self.entry = entry
        state = RoomState(room: room.rawValue, account: owner.rawValue)
        authors = RoomAuthorsModel(room: room.rawValue)
        if let entry { state.apply(entry: entry) }
    }

    deinit {
        eventsTask?.cancel()
        tickTask?.cancel()
        publishTask?.cancel()
    }

    var roomJID: String { room.rawValue }
    var chatJID: String { RoomAddress.chat(room.rawValue) }

    private var service: RoomService? {
        guard let api = environment.api() else { return nil }
        return RoomService(api: api, account: owner.rawValue, room: room.rawValue)
    }

    // MARK: Lifecycle

    /// Every screen of the room calls this while it is up; the backend is
    /// listened to while one of them is.
    func start() async {
        startCount += 1
        guard eventsTask == nil else { return }
        adoptDestroyed()
        guard let runtime = environment.runtime() else { return }
        isOnline = await runtime.state(for: owner).permitsOnlineActions
        let owner = owner
        let room = room.rawValue
        let events = await runtime.events { RoomViewModel.wants($0, owner: owner, room: room) }
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        await reload()
    }

    func stop() {
        startCount = max(0, startCount - 1)
        guard startCount == 0 else { return }
        eventsTask?.cancel()
        eventsTask = nil
        tickTask?.cancel()
        tickTask = nil
        publishNow()
    }

    /// Read the room again (on open and on every reconnect). The events that
    /// land while the answers come in are held and folded in after the
    /// snapshot, so a join seen meanwhile is not undone by an older answer.
    func reload() async {
        guard let service, buffered == nil else { return }
        buffered = []
        var loaded = await service.load()
        // A hosted call is known only from its events; the room's own status does not name it.
        if loaded.call == RoomCallState(), state.call.room != roomJID {
            loaded.call = state.call
        }
        // What the events already said about lists and the chat row is kept.
        loaded.members = state.members
        loaded.outcasts = state.outcasts
        if let entry { loaded.apply(entry: entry) }
        if loaded.presence == .unknown { loaded.presence = state.presence }
        loaded.exit = state.exit
        loaded.bookmarked = state.bookmarked
        set(loaded)
        let held = buffered ?? []
        buffered = nil
        for event in held {
            await handle(event)
        }
        if state.info?.membersOnly == true || state.me.isAdminOrOwner {
            await loadMembers()
        }
        await loadAuthors()
        mucsubSupported = (try? await service.api.mucsubSupported(owner.rawValue, jid: roomJID)) ?? false
    }

    // MARK: Lists

    /// Whether the list came.
    @discardableResult
    func loadMembers() async -> Bool {
        guard let service, let members = await service.members() else { return false }
        var next = state
        next.members = members
        next.stale.remove(.members)
        set(next)
        await prepareEncryption()
        return true
    }

    /// Bundles fetched ahead of the first encrypted send (§4 p. 9), once per
    /// member and session, at most `prepareLimit` at a time.
    private func prepareEncryption() async {
        guard state.omemo?.enabled == true, let api = environment.api() else { return }
        let pending = (state.members ?? []).map { $0.jid.lowercased() }
            .filter { $0 != owner.rawValue && !prepared.contains($0) }
            .prefix(Self.prepareLimit)
        for jid in pending {
            prepared.insert(jid)
            await api.omemoPrepareChat(owner.rawValue, jid: jid)
        }
    }

    static let prepareLimit = 20
    private var prepared = Set<String>()

    /// Whether the list came; a refusal is said in `lastError`.
    @discardableResult
    func loadOutcasts() async -> Bool {
        guard let service else { return false }
        do {
            let list = try await service.outcasts()
            var next = state
            next.outcasts = list
            next.stale.remove(.outcasts)
            set(next)
            return true
        } catch {
            report(error)
            return false
        }
    }

    func loadSubscribers() async {
        guard let service else { return }
        subscribers = try? await service.api.mucsubSubscribers(owner.rawValue, jid: roomJID)
    }

    private func loadAuthors() async {
        guard let api = environment.api() else { return }
        if let names = try? await api.authorGet(owner.rawValue, chat: chatJID) {
            authors.setNames(names)
        }
        refreshRealJIDs()
        await askColors()
    }

    /// The real JIDs the room shows, once per flush.
    private func refreshRealJIDs() {
        var jids: [String: String] = [:]
        for occupant in state.occupants.values {
            if let jid = occupant.jid, !jid.isEmpty {
                jids[occupant.nick] = String(jid.split(separator: "/", maxSplits: 1).first ?? Substring(jid)).lowercased()
            }
        }
        authors.setRealJIDs(jids)
    }

    /// The colours of the nicks never asked for, in one ask; a failed ask
    /// is forgotten, so the next change asks again.
    private func askColors() async {
        let nicks = Set(state.occupants.keys).union(state.members?.compactMap(\.nick) ?? [])
            .filter { !$0.isEmpty && authors.colors[$0] == nil && !colorsAsked.contains($0) }
        guard !nicks.isEmpty, let api = environment.api() else { return }
        colorsAsked.formUnion(nicks)
        if let colors = try? await api.colorBatch(jids: [], nicks: Array(nicks)) {
            authors.mergeColors(colors)
        } else {
            colorsAsked.subtract(nicks)
        }
    }

    // MARK: Events

    private func handle(_ event: XMPPEvent) async {
        guard event.account == owner else { return }
        if buffered != nil, Self.foldsIntoState(event.kind) {
            buffered?.append(event)
            return
        }
        switch event.kind {
        case .room(let roomEvent):
            guard roomEvent.room == roomJID else { return }
            dropCaptcha(after: roomEvent)
            var next = state
            guard next.apply(roomEvent) else { return }
            set(next, held: Self.isOthersPresence(roomEvent, before: state, after: next))
            await afterChange(roomEvent)

        case .groupCall(let callEvent):
            var next = state
            if next.apply(callEvent) { set(next) }
            noteUnsealedLeg(callEvent)

        case .chatListItem(let row) where RoomAddress.sameChat(row.jid, chatJID):
            entry = row
            var next = state
            if next.apply(entry: row) { set(next) }

        case .chatListRemove(let jid) where RoomAddress.sameChat(jid, chatJID):
            entry = nil

        case .messageChatState(let jid, let chatState, let nick) where RoomAddress.room(jid) == roomJID && !nick.isEmpty:
            var next = state
            if next.noteChatState(nick: nick, state: chatState, now: Date()) {
                set(next)
                startTicking()
            }

        case .authorChanged(let chat, let names) where RoomAddress.room(chat) == roomJID:
            for (from, name) in names { authors.setName(name, for: from) }

        case .captchaChallenge(let challenge) where RoomAddress.room(challenge.from) == roomJID:
            captcha = challenge
            isCaptchaHidden = false

        case .connectionState(let connection):
            let wasOnline = isOnline
            isOnline = connection.permitsOnlineActions
            // libtacky forgets its challenges with the stream.
            if !isOnline { captcha = nil }
            if case .ready = connection, !wasOnline {
                await reload()
            }

        default:
            break
        }
    }

    private static func foldsIntoState(_ kind: XMPPEventKind) -> Bool {
        switch kind {
        case .room, .groupCall, .chatListItem, .messageChatState: return true
        default: return false
        }
    }

    private func afterChange(_ event: RoomEvent) async {
        if state.stale.contains(.members), mayRetry(.members) {
            noteRead(.members, loaded: await loadMembers())
        }
        if state.stale.contains(.outcasts), mayRetry(.outcasts) {
            noteRead(.outcasts, loaded: await loadOutcasts())
        }
        if state.stale.contains(.subscription), let api = environment.api() {
            let subscribed = (try? await api.mucsubSubscribed(owner.rawValue, jid: roomJID)) == true
            // Copied after the answer: what landed meanwhile is kept.
            var next = state
            next.subscription = subscribed ? state.me.nick : nil
            next.stale.remove(.subscription)
            set(next)
        }
        switch event {
        case .presence, .nickChanged, .joined:
            // With the burst, not awaited here: per presence it held the
            // events and redrew every row and the members page.
            holdsAuthors = true
            flushSoon()

        default:
            break
        }
    }

    /// Take the next state. `held`: another occupant's presence, whose
    /// redraw waits for the burst it comes in (`flushSoon`); anything
    /// else -- our own standing, the room's -- is drawn at once.
    private func set(_ next: RoomState, held: Bool = false) {
        guard next != state else { return }
        if held {
            state = next
            holdsPublish = true
            flushSoon()
        } else {
            objectWillChange.send()
            holdsPublish = false
            state = next
            sectionsCache = [:]
        }
        authors.setCanModerate(next.abilities.canModerateMessages)
        if let notice = next.notice, notice.id != lastNoticeID {
            lastNoticeID = notice.id
            toast = Self.text(of: notice.kind)
        }
    }

    private func startTicking() {
        guard tickTask == nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let tick = self?.typingTick else { return }
                try? await Task.sleep(for: tick)
                guard let self, !Task.isCancelled else { return }
                now = Date()
                if state.typingNicks(now: now).isEmpty {
                    tickTask = nil
                    return
                }
            }
        }
    }
}

// MARK: - The names of the room's people

extension RoomViewModel {
    /// The display name of a bare JID for the encryption lines and the
    /// readers: a present occupant's nick, else a member's, else the JID.
    func displayName(ofJID jid: String) -> String {
        let bare = jid.split(separator: "/", maxSplits: 1).first.map { $0.lowercased() } ?? ""
        if let names = jidNames { return names[bare] ?? jid }
        // A present occupant's nick (of two devices, the first by nick), then the member list's.
        var names: [String: String] = [:]
        for occupant in state.occupants.values.sorted(by: { $0.nick < $1.nick }) {
            guard let key = occupant.jid?.split(separator: "/", maxSplits: 1).first?.lowercased(), !key.isEmpty, names[key] == nil else { continue }
            names[key] = occupant.nick
        }
        for member in state.members ?? [] {
            guard let nick = member.nick, !nick.isEmpty, names[member.jid.lowercased()] == nil else { continue }
            names[member.jid.lowercased()] = nick
        }
        jidNames = names
        return names[bare] ?? jid
    }
}

extension RoomViewModel {
    /// everyone the `@` autocomplete can offer (`RoomState.mentionCandidates`)
    var mentionCandidates: [MentionCandidate] { mentionLists().candidates }

    var mentionNicks: [String] { mentionLists().nicks }

    private func mentionLists() -> (candidates: [MentionCandidate], nicks: [String]) {
        if let mentions { return mentions }
        let candidates = state.mentionCandidates
        let lists = (candidates: candidates, nicks: candidates.map(\.nick))
        mentions = lists
        return lists
    }
}

// MARK: - The member list, and the redraws a presence burst makes

extension RoomViewModel {
    /// The member list as the members page draws it (§5.6), worked out once
    /// per state, query and block list.
    func memberSections(query: String = "", blocked: Set<String> = []) -> [RoomPresentation.MemberGroup] {
        let key = SectionsKey(query: query, blocked: blocked)
        if let sections = sectionsCache[key] { return sections }
        sectionBuilds += 1
        let sections = RoomPresentation.memberSections(state, query: query, blocked: blocked)
        sectionsCache[key] = sections
        return sections
    }

    /// Every row of the member list, in its order.
    var memberRows: [RoomPresentation.MemberRow] {
        memberSections().flatMap(\.rows)
    }

    /// A held change lands a frame after a quiet spell, then at most every
    /// `steadyGap` while the presences keep coming, as the chat list lands
    /// its rows (web's batch.ts `steadyTimer`): a big room's join burst
    /// redrew the members page, the card over it and the chat behind it
    /// once per presence.
    nonisolated static let batchDelay: Duration = .milliseconds(16)
    nonisolated static let steadyGap: Duration = .milliseconds(250)

    nonisolated static func publishWait(lastPublish: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Duration {
        guard let lastPublish else { return batchDelay }
        return max(batchDelay, lastPublish + steadyGap - now)
    }

    private func flushSoon() {
        guard publishTask == nil else { return }
        let wait = Self.publishWait(lastPublish: lastHeldPublish, now: .now)
        publishTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, !Task.isCancelled else { return }
            publishTask = nil
            lastHeldPublish = .now
            flush()
        }
    }

    /// The held state drawn, its sections worked out again when next
    /// asked, and the authors' real JIDs and colours for the burst: all
    /// in one turn, so the page draws them once.
    private func flush() {
        if holdsPublish {
            holdsPublish = false
            objectWillChange.send()
            sectionsCache = [:]
        }
        if holdsAuthors {
            holdsAuthors = false
            refreshRealJIDs()
            Task { [weak self] in await self?.askColors() }
        }
    }

    /// A held change drawn now (the last screen leaving does not drop it).
    private func publishNow() {
        guard publishTask != nil else { return }
        publishTask?.cancel()
        publishTask = nil
        flush()
    }

    /// Another occupant came, went or changed their presence, and nothing
    /// of ours moved with it.
    private static func isOthersPresence(_ event: RoomEvent, before: RoomState, after: RoomState) -> Bool {
        switch event {
        case .presence, .unavailable:
            return before.me == after.me && before.presence == after.presence && before.exit == after.exit

        default:
            return false
        }
    }

    private func mayRetry(_ list: RoomState.Stale) -> Bool {
        guard let retry = staleRetry[list] else { return true }
        return ContinuousClock.now >= retry.notBefore
    }

    /// A failed read waits twice as long as the last before it is tried
    /// again (2 s, then up to 5 min); a read that came clears the wait.
    private func noteRead(_ list: RoomState.Stale, loaded: Bool) {
        guard !loaded else {
            staleRetry[list] = nil
            return
        }
        let wait = min((staleRetry[list]?.wait ?? .seconds(1)) * 2, .seconds(300))
        staleRetry[list] = (ContinuousClock.now + wait, wait)
    }
}

// MARK: Actions (§3)

extension RoomViewModel {
    func perform(_ action: OccupantAction, nick: String, jid: String, reason: String? = nil) async {
        await run { try await $0.perform(action, nick: nick, jid: jid, reason: reason) }
    }

    func unban(_ jid: String) async {
        await run { try await $0.unban(jid) }
    }

    func setSubject(_ subject: String) async {
        guard let api = environment.api() else { return }
        await api.mucSetSubject(owner.rawValue, jid: roomJID, subject: subject)
    }

    /// Admit and invite; the refused ones come back with the room's words.
    func invite(_ jids: [String], reason: String? = nil) async -> [String: String] {
        guard let service else { return [:] }
        isWorking = true
        defer { isWorking = false }
        // Only an admin or owner may name members; anyone else's invite to a
        // members-only room (where it allows invites) is admitted by the room itself.
        return await service.invite(jids, membersOnly: isMembersOnly && state.me.isAdminOrOwner, reason: reason)
    }

    func leave() async {
        await service?.leave(unsubscribe: state.subscription != nil)
        didForget = true
    }

    func remove(clearHistory: Bool) async {
        await service?.remove(unsubscribe: state.subscription != nil, clearHistory: clearHistory)
        didForget = true
    }

    func destroy(reason: String?) async {
        let destroyed = await run { try await $0.destroy(reason: reason) }
        if destroyed { didForget = true }
    }

    /// Back into the room: with a new nick or password when the refusal asked for one.
    func rejoin(nick: String? = nil, password: String? = nil) async {
        guard let api = environment.api() else { return }
        if nick != nil || password != nil {
            await api.bookmarksJoin(owner.rawValue, jid: roomJID, nick: nick ?? state.me.nick, password: password ?? "")
        } else if state.bookmarked == false || entry?.autojoin == false {
            await api.bookmarksJoin(owner.rawValue, jid: roomJID, nick: state.me.nick)
        } else {
            await api.bookmarksForceJoin(owner.rawValue, jid: roomJID)
        }
        await api.chatReopen(owner.rawValue, jid: chatJID)
    }

    /// The bookmark's autojoin (anotherim-js muc-details.ts `#autojoinRow`):
    /// on bookmarks the group and joins it now and on every connect; off
    /// leaves it and keeps the bookmark. The switch follows the row's next
    /// `chatlist <Item>`.
    func setAutojoin(_ on: Bool) async {
        guard let api = environment.api() else { return }
        if on {
            await api.bookmarksJoin(owner.rawValue, jid: roomJID, nick: state.me.nick)
        } else {
            await api.bookmarksLeave(owner.rawValue, jid: roomJID)
        }
    }

    func setNick(_ nick: String) async {
        let trimmed = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != state.me.nick, let api = environment.api() else { return }
        await api.bookmarksNick(owner.rawValue, jid: roomJID, nick: trimmed)
    }

    func setRoomAvatar(_ data: Data?) async {
        await run { try await $0.api.mucSetAvatar(self.owner.rawValue, jid: self.roomJID, data: data) }
    }

    /// The checked switch: an ineligible room's refusal is shown, not hidden.
    func setEncryption(_ enabled: Bool) async {
        await run { try await $0.api.omemoSetEnabledChecked(self.owner.rawValue, jid: self.roomJID, enabled: enabled) }
        if let status = try? await service?.api.omemoRoomStatus(owner.rawValue, jid: roomJID) {
            var next = state
            next.apply(.omemoStatus(room: roomJID, status: status))
            set(next)
        }
    }

    /// The group's level, the one its chat-list row and menus show (its
    /// `notify`), not the bookmark's XEP-0492 word, which libtacky ranks
    /// under it (BUG_89_room_unmute_keeps_muted: "All messages" here while
    /// the row stayed muted). Nil until the row is known.
    var notificationMode: RoomPresentation.NotificationMode? {
        entry.map { RoomPresentation.NotificationMode(entry: $0) }
    }

    /// Set the level; the row's next `chatlist <Item>` shows it.
    func setNotificationMode(_ mode: RoomPresentation.NotificationMode) async {
        guard let api = environment.api() else { return }
        await MuteActions.setLevel(mode, api: api, owner: owner, jid: chatJID)
    }

    func setFollowed(_ followed: Bool) async {
        guard let service else { return }
        if followed {
            if await service.subscribeIfSupported(nick: state.me.nick) {
                var next = state
                next.subscription = state.me.nick
                set(next)
            } else {
                lastError = String(localized: "Rooms.follow.error", defaultValue: "The server did not let this device follow the group")
            }
        } else {
            await run { try await $0.api.mucsubUnsubscribe(self.owner.rawValue, jid: self.roomJID) }
            var next = state
            next.subscription = nil
            set(next)
        }
    }

    func requestVoice() async {
        guard let api = environment.api() else { return }
        await api.mucRequestVoice(owner.rawValue, jid: roomJID)
        toast = String(localized: "Rooms.voice.requested", defaultValue: "Asked the moderators for permission to write")
    }

    func answer(_ request: RoomVoiceRequest, allow: Bool) async {
        guard let api = environment.api() else { return }
        await api.mucAnswerVoiceRequest(owner.rawValue, jid: roomJID, nick: request.nick, requester: request.from, allow: allow)
        var next = state
        next.resolveVoiceRequest(nick: request.nick)
        set(next)
    }

    func hideCaptcha() {
        if captcha != nil { isCaptchaHidden = true }
    }

    func showCaptcha() {
        isCaptchaHidden = false
    }

    func answerCaptcha(_ values: TackyArgs) async {
        guard let challenge = captcha else { return }
        let accepted = await run { try await $0.api.captchaAnswer(self.owner.rawValue, id: challenge.id, values: values) }
        if accepted { captcha = nil }
    }

    func cancelCaptcha() async {
        guard let challenge = captcha, let api = environment.api() else { return }
        await api.captchaCancel(owner.rawValue, id: challenge.id)
        captcha = nil
    }

    // MARK: Group calls (§3.7)

    /// Whether a group call may start now; says why not when it may not.
    private func lineIsFree() -> Bool {
        guard environment.audio()?.hasLiveOneToOneCall == true else { return true }
        lastError = String(localized: "Rooms.call.busy", defaultValue: "Finish the current call first")
        return false
    }

    @discardableResult
    func startCall(video: Bool, allowClear: Bool = false) async -> Bool {
        guard lineIsFree() else { return false }
        return await run(clearRetry: allowClear ? nil : .start(video: video)) { try await $0.api.groupcallStart(self.owner.rawValue, chat: self.roomJID, video: video, allowClear: allowClear) }
    }

    @discardableResult
    func joinCall(video: Bool, allowClear: Bool = false) async -> Bool {
        guard lineIsFree() else { return false }
        let callRoom = state.call.room.isEmpty ? roomJID : state.call.room
        return await run(clearRetry: allowClear ? nil : .join(video: video)) { try await $0.api.groupcallJoin(self.owner.rawValue, room: callRoom, video: video, allowClear: allowClear) }
    }

    /// The yes mid-call: the legs refused for want of encryption are dialled again unencrypted.
    func allowClearInCall() async {
        clearLegAsk = nil
        guard !state.call.room.isEmpty, state.call.joined else { return }
        let callRoom = state.call.room
        await run { try await $0.api.groupcallAllowClear(self.owner.rawValue, room: callRoom) }
    }

    func leaveCall() async {
        guard !state.call.room.isEmpty, state.call.joined || state.call.active else { return }
        await run { try await $0.api.groupcallLeave(self.owner.rawValue, room: self.state.call.room) }
    }

    // MARK: Errors

    /// One action: whether it went through. A failure is said once in
    /// `lastError`; success is never judged by an older error still shown.
    @discardableResult
    /// With `clearRetry`, libtacky's "cannot be encrypted" is the question `clearCallAsk` instead.
    private func run(clearRetry: ClearCallAsk? = nil, _ body: @escaping (RoomService) async throws -> Void) async -> Bool {
        guard let service else {
            lastError = XMPPError.notRunning.message
            return false
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await body(service)
            return true
        } catch {
            if let clearRetry, GroupCallClear.isRefusal(error) {
                clearCallAsk = clearRetry
            } else {
                report(error)
            }
            return false
        }
    }

    private func report(_ error: any Error) {
        lastError = XMPPError.from(error).message
        environment.log("room", owner, room, error)
    }
}

// MARK: A room that ended

// A room that ended, and a join held for a CAPTCHA: what the gate over the
// composer offers in place of Join (anotherim-js views/room-gate.ts).

extension RoomViewModel {
    /// What stands in place of the composer now; `nil` to write.
    var gate: RoomPresentation.Gate? {
        RoomPresentation.gate(state, autojoin: entry?.autojoin == true, isOnline: isOnline, verifying: captcha != nil && isCaptchaHidden)
    }

    /// A destroy or a `<Gone>` heard while the chat was closed, taken in
    /// unless we are on our way back in.
    func adoptDestroyed() {
        guard let end = environment.destroyedRooms()?.end(account: owner.rawValue, room: roomJID),
              state.exit == nil, state.presence != .joined, state.presence != .joining
        else { return }
        var next = state
        next.exit = .destroyed(reason: end.reason, altRoom: end.altRoom)
        set(next)
    }

    /// The challenge goes when the room lets us in anyway, the join fails
    /// or ends (anotherim-js state/captcha.ts).
    func dropCaptcha(after event: RoomEvent) {
        guard captcha != nil else { return }
        switch event {
        case .joined, .left, .error:
            captcha = nil
            isCaptchaHidden = false

        default:
            break
        }
    }

    /// A destroyed room's bookmark away and its chat out of the list, the
    /// history kept (anotherim-js views/room-gate.ts `#remove`).
    func removeDestroyed() async {
        guard let api = environment.api() else { return }
        await api.bookmarksRemove(owner.rawValue, jid: roomJID)
        await api.chatClose(owner.rawValue, jid: chatJID)
        didForget = true
    }

    /// The room the destroy named, bookmarked and joined under our nick;
    /// the room to open, `nil` when there is none.
    func joinAltRoom() async -> BareJID? {
        guard case .destroyed(_, let altRoom) = state.exit, !altRoom.isEmpty,
              let alt = try? BareJID(altRoom), let api = environment.api()
        else { return nil }
        await api.bookmarksJoin(owner.rawValue, jid: alt.rawValue, nick: state.me.nick)
        return alt
    }
}
