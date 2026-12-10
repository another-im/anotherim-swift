import Combine
import Foundation
import SwiftUI
import UIKit

// swiftlint:disable file_length

/// A row the list should scroll to (a jump landed there); `token` makes a
/// repeat of the same row a new command.
struct ChatScrollRequest: Equatable {
    let id: ChatScreenItem.ID
    var position: ScrollEngineScrollPosition = .center
    var animated = true
    let token: UInt64
}

/// The open chat over Tacky: the window of history paged 50 rows at a time
/// (`message history`, tagged `<chat>/<dir>`, the JS `state/history.ts`
/// model row for row), the live events keyed by `jid == chat`, the read
/// markers, the composer's draft synced through PEP (`DraftSync`,
/// NOTIFY.md §3), the OMEMO switch (F2), the blocked gate (NOTIFY.md §4)
/// and the header's calls and mute (porting guide §B, §C).
///
/// Rows are `TackyMessage`s keyed by `timestamp` (microseconds), kept
/// oldest first as the list draws them.
@MainActor
// swiftlint:disable:next type_body_length
final class ChatViewModel: ObservableObject {
    enum HistoryDirection: String, CaseIterable, Sendable {
        case initial = "init"
        case old
        case new
        case catchup
        case goto
        /// The window read again in place (`message Cleared`).
        case fresh
    }

    static let pageSize = 50
    /// How long a jumped-to row stays tinted (the JS `HIGHLIGHT_MS`).
    static let highlightDuration: Duration = .milliseconds(1600)
    /// how long the list gets to land on the new messages line before reading counts
    static let landingSettle: Duration = .milliseconds(400)
    /// The most rows the window's read after a catch-up asks beyond its own.
    static let refillCap = 1000

    // MARK: Published state

    /// The window, oldest first. Not published: the list draws `items`,
    /// which every change here rebuilds or patches.
    private(set) var messages: [TackyMessage] = [] {
        didSet {
            bouncedMemo = nil
            // The thumbnails of the rows that came, decoded ahead of their cells.
            AttachmentThumbCache.prewarm(Self.arrived(messages, after: oldValue))
        }
    }
    /// The rows a change brought, for their thumbnails: an older page at the front, newer rows at the
    /// end; any other change (a window read anew, a row patched) the window itself, of which the
    /// newest are taken.
    nonisolated static func arrived(_ messages: [TackyMessage], after old: [TackyMessage]) -> ArraySlice<TackyMessage> {
        let added = messages.count - old.count
        guard added > 0, !old.isEmpty else { return messages[...] }
        if messages.last?.timestamp == old.last?.timestamp { return messages.prefix(added) }
        if messages.first?.timestamp == old.first?.timestamp { return messages.suffix(added) }
        return messages[...]
    }

    @Published private(set) var items: [ChatScreenItem] = [] {
        didSet { marks.set(items: items) }
    }
    /// The chat row, when the list had it or the backend gave it since.
    @Published private(set) var entry: ChatEntry?
    @Published private(set) var isInitialLoading = false
    @Published private(set) var isLoadingOlder = false
    /// Why an `init` or `old` page failed, for the pill; `nil` otherwise.
    @Published private(set) var historyError: String?
    /// An older page came back empty: the archive is dry for now.
    @Published private(set) var olderExhausted = false
    /// The window holds the chat's newest row.
    @Published private(set) var atTail = true
    @Published private(set) var isOnline = false
    @Published private(set) var isBlocked = false
    @Published private(set) var canSend = false
    @Published private(set) var canCall = false
    /// The logged calls' telephones (ChatCallLog.swift): the header's call, the same media again.
    private(set) lazy var callBack = ChatCallBack(calls: appEnv.calls) { [weak self] video in
        self?.startCall(video: video)
    }
    /// `nil` while `omemo is_enabled` has not answered; the padlock is drawn once known.
    @Published private(set) var omemoEnabled: Bool?
    /// The peer's devices as `omemo trust_list` reports them; `nil` until it answers.
    @Published private(set) var omemoDevices: [OmemoTrustRow]?
    @Published private(set) var peerDisplayName: String? {
        // the 1:1 reader is named as the header names the peer
        didSet { if !isGroupChat, peerDisplayName != oldValue { readers.rename() } }
    }
    @Published private(set) var lastError: String?
    @Published private(set) var scrollRequest: ChatScrollRequest?
    @Published private(set) var highlightedTimestamp: Int64?
    /// Messages from another chat forwarded here, over the composer for a
    /// comment until Send or the cross (ChatForwardPicker.swift).
    @Published var pendingForward: ChatPendingForward?
    /// The files waiting over the composer for Send (ComposerTray.swift), kept with the chat.
    let tray: ComposerTray
    /// The composer's words; edited through `setDraftText` so the draft rule hears it.
    /// Every new draft, typed or put there, reaches the link chip.
    @Published private(set) var draftText = "" {
        didSet { linkPreviews.typed(draftText) }
    }
    /// The composer's link preview chip (ComposerLinkPreviewChip.swift).
    private(set) lazy var linkPreviews = ComposerLinkPreviews(appEnv: appEnv, acc: owner.rawValue)
    /// The chat's sounds, one at a time, each handing over to the next newer one (ChatAudioPlayer.swift);
    /// a bubble's play button goes through it.
    private(set) lazy var audio = makeAudio()

    /// The bubbles' files' states, one subscription for the chat (AttachmentStateHub.swift).
    private(set) lazy var attachmentStates = AttachmentStateHub(account: owner) { [weak appEnv] in
        try? appEnv?.attachmentService()
    }

    let owner: BareJID
    let peer: BareJID
    /// The `chat` argument of every `message` frame: the peer's bare JID,
    /// or a room's `room@service?join`.
    let chatJID: String
    /// A XEP-0045 room (GROUPCHATS-SPEC.md): `peer` is the room's bare JID.
    let isGroupChat: Bool
    /// The room's state and actions; `nil` in a 1:1 chat.
    let room: RoomViewModel?
    /// The account's own pinned messages of this chat (ChatPins.swift).
    let pins: ChatPinsModel
    /// Who read the chat -- a room's occupants, a 1:1 chat's peer -- for each
    /// read row of ours and its menu's views (ChatReaders.swift).
    let readers: ChatReadersModel
    /// The other accounts this chat can be opened on (ChatSendAs.swift); observed on its own, it does
    /// not redraw the chat.
    let sendAs: ChatSendAs
    /// Finding a message in this chat (ChatSearch.swift).
    let search: ChatSearchModel
    /// Their contact request, answered in the chat (ChatContactRequest.swift); observed on its own.
    let contactRequest: ChatContactRequest
    /// The messages picked out with Select (ChatSelection.swift).
    let selection = ChatSelectionModel()
    /// The chat's scheduled messages and whether it can be scheduled (ChatSchedule.swift).
    let schedule: ChatSchedule
    /// The chat's disappearing-messages timer (ChatDisappearing.swift).
    let disappearing: ChatDisappearing
    /// The 1:1 header's line under the name (ChatPeerPresence.swift).
    let peerPresence: ChatPeerPresence

    // MARK: Private state

    private let appEnv: AppEnvironment
    private let draftSync: DraftSync
    private var draftListener: UUID?
    private var runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?
    /// Files on their way out of this chat, oldest first: the upload runs
    /// until `message send_file`, then the row arrives as `message New` and
    /// the entry leaves. A failed one stays for Retry or Remove.
    @Published private(set) var pendingUploads: [PendingUpload] = []
    private var uploadsTask: Task<Void, Never>?
    private var inflight: [HistoryDirection: UInt64] = [:]
    /// The task awaiting each direction's page. `message cancel` makes the
    /// backend skip the reply, never send one, so the waiting request is
    /// cancelled here too or it would sit until TackyBackend's timeout.
    private var inflightTasks: [HistoryDirection: Task<Void, Never>] = [:]
    private var generation: UInt64 = 0
    private var failed: Set<HistoryDirection> = []
    private var catchupBusy = false
    /// The read ticks (a `Status` of `remote_status` alone) that came during
    /// a catch-up bracket, by row stamp, applied in one redraw when it
    /// closes (web's history.ts `#heldTicks`): a catch-up's flood of
    /// receipts redrew the open chat once per tick.
    private var heldTicks: [Int64: String] = [:]
    /// The `fresh` read's limit, and the rows that landed live while it was
    /// out: the read may have been answered before them.
    private var freshLimit = 0
    private var landedDuringFresh: Set<Int64> = []
    private var tailTimestamp: Int64 = 0
    /// The newest row the window holds that the store vouches for: from a
    /// page, or live with no catch-up bracket open. A reconcile pages from
    /// here, not from a row that landed live mid-sync above the sync's rows.
    private var synced: Int64 = 0
    /// The last watermark sent; never sends one at or below it.
    private var markedRead: Int64 = 0 {
        didSet { if markedRead > oldValue { mentions.read(upTo: markedRead) } }
    }
    /// The mentions of us past the read point not on screen yet this visit (ChatMentions.swift).
    @Published private var mentions = ChatMentions()
    /// The rows the list shows now, as `rowsShown` told them.
    private var shownRows: Set<ChatScreenItem.ID> = []
    /// The nicks picked from the `@` list (or by a long press on an author) for the message being
    /// written: a member who is out, and the whole room, are named only when picked (anotherim-js
    /// state/mentions.ts).
    private var pickedMentions: Set<String> = []
    private var highlightTask: Task<Void, Never>?
    private var typingTask: Task<Void, Never>?
    private var composingSent = false
    /// Takes the peer's "typing" down when no other chat state follows it.
    private var peerTypingTask: Task<Void, Never>?
    /// How long the peer's `composing` holds without another: a client that
    /// went away mid-word (closed, offline, a lost `paused`) never says it
    /// stopped. Rooms count their typists the same way (RoomState.typingTimeout).
    var peerTypingTimeout: Duration = .seconds(15)
    private var scrollToken: UInt64 = 0
    private var omemoPrepared = false
    private var vcardFetchRequested = false
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var isActive = false
    /// The screens holding the chat, a covered one too (a page pushed over
    /// it). The wide window's pane can hold two for a moment, the one going
    /// and the one coming, and the going one's stop may land after the
    /// coming one's start: only the last stops it.
    private var screens = 0
    /// The screens of those on top, not covered: the chat is read while one is.
    private var shownScreens = 0
    /// The wide window's pane keeps the chat (`ChatPane`): a window made
    /// narrow and wide again finds it open, as web keeps its open chat
    /// (store.ts `#reseed`), not read again from its newest page.
    private var heldByPane = false
    private var isVisible = false
    private var isAppActive = true
    private var isAtBottom = true
    /// Where the list was left, for the next screen of the same open chat
    /// (the pane's, after the window was narrow): nil at the newest row.
    var readerPlace: ScrollEngineReaderPlace<ChatScreenItem.ID>?
    private var initialDisplayName: String?
    private var roomChange: AnyCancellable?
    /// The room's `start` was called for this stay and waits for its `stop`.
    private var holdsRoom = false
    private var marksChange: [AnyCancellable] = []
    /// The rows' pin glyphs and check circles, kept (ChatSelection.swift).
    private var marks: ChatRowMarks
    /// `strangerBounced` for the window as it is; `nil` once it changed.
    private var bouncedMemo: Bool?
    /// The roster's standing, read for a chat that has no row.
    @Published private(set) var rosterStanding: ChatPresenceGateState.Standing?
    /// the contact's domain is a gateway to another network: the presence gate lets it be written to
    @Published private(set) var isBehindGateway = false
    private var scheduleChange: AnyCancellable?
    private var disappearingChange: AnyCancellable?
    private var presenceChange: AnyCancellable?
    /// A message the screen lands on when it opens, a search hit's (the
    /// chat list's message search); 0 opens on the newest page. Taken once.
    var landingTimestamp: Int64 = 0
    /// The row the new messages line stands over, for this visit.
    private var firstUnread: Int64?
    private var readPoint: Int64?
    /// The read point this visit opened with, kept once the line is
    /// placed: a catch-up that covered the opening may bring unread rows
    /// from under the line (`refilled`).
    private var visitReadPoint: Int64?
    private var soughtReadPoint = false
    // a jump the reader asked for this visit: the read point coming after it moves nobody
    private var jumpedThisVisit = false
    private var holdsReading = false
    /// Reading waits for the catch-up the opening was drawn under: marking
    /// the newest row read would read the rows its holes still hide.
    private var readingHeldForCatchup = false
    /// A window-drawing page (`init`, a jump's) was asked or answered while
    /// a catch-up covered the chat: libtacky drew it over the holes the run
    /// had yet to fill, so it is read again at the run's `<CatchupDone>`
    /// (HANDBOOK, `message history`).
    private var drawnUnderCatchup = false
    /// That read (`fresh`) is out: the line is placed again when it lands.
    private var refilling = false
    // a read again for the window's own span: what is newer is the tail's check (`reconcile`)
    private var refillCeiling: Int64?
    /// The row the catch-up page out was asked after: a row vouched live
    /// while it was out is past the hole the page may leave.
    private var catchupAfter: Int64 = 0
    /// The rows the next `fresh` read asks beyond the window's own.
    private var freshExtra = 0
    /// The catch-up brackets heard, so the runtime's answer about one
    /// (`learnCatchup`) never overrides a bracket heard while it was asked.
    private var catchupEvents: UInt64 = 0
    private var visit: UInt64 = 0

    /// `entry` is the chat list's row when the screen was opened from it;
    /// a screen that only has the JID leaves it out and the row is read.
    init(
        appEnv: AppEnvironment,
        owner: BareJID,
        peer: BareJID,
        entry: ChatEntry? = nil,
        displayName: String? = nil,
        isRoom: Bool? = nil
    ) {
        self.appEnv = appEnv
        self.owner = owner
        self.peer = peer
        let isGroupChat = isRoom ?? entry?.isRoom ?? false
        self.isGroupChat = isGroupChat
        chatJID = isGroupChat ? RoomAddress.chat(peer.rawValue) : peer.rawValue
        room = isGroupChat ? RoomViewModel(appEnv: appEnv, owner: owner, room: peer, entry: entry) : nil
        pins = ChatPinsModel(owner: owner, chatJID: chatJID)
        readers = ChatReadersModel(owner: owner, chatJID: chatJID)
        search = ChatSearchModel(owner: owner, chat: chatJID, api: { try? appEnv.api() })
        contactRequest = ChatContactRequest(owner: owner, peer: peer)
        sendAs = ChatSendAs(
            owner: owner, chatJID: chatJID,
            enabled: { [weak appEnv] in await MainActor.run { appEnv?.accounts.filter(\.enabled).map(\.bareJID) ?? [] } },
            holds: { [weak appEnv, chatJID] account in appEnv?.heldChatRow?(account, chatJID).map { !$0.closed } ?? false }
        )
        marks = ChatRowMarks()
        schedule = ChatSchedule(owner: owner, chat: chatJID, api: { try? appEnv.api() })
        disappearing = ChatDisappearing(owner: owner, chat: chatJID, api: { try? appEnv.api() })
        tray = appEnv.composerTrays.tray(account: owner, chat: chatJID)
        peerPresence = ChatPeerPresence(acc: owner.rawValue, jid: peer.rawValue, isSelf: !isGroupChat && (peer == owner || entry?.selfChat == true), entry: entry)
        self.entry = entry
        initialDisplayName = displayName
        peerDisplayName = displayName
        let api = try? appEnv.api()
        let openedKind = entry?.kind
        draftSync = DraftSync(publish: { _, jid, text in
            let secret = SecretChat.isSecret(jid: jid, kind: appEnv.heldChatRow?(owner, jid)?.kind ?? openedKind)
            return await ChatDrafts.write(text, owner: owner, jid: jid, secret: secret, sync: appEnv.sync, api: api)
        })
        if !SecretChat.isSecret(jid: chatJID, kind: openedKind), let stored = appEnv.sync.value(owner, ChatDrafts.key(chatJID)) {
            let words = ChatDrafts.words(stored)
            if !words.isEmpty {
                draftText = words
                _ = draftSync.incoming(acc: owner.rawValue, jid: chatJID, text: words, stamp: String(stored.stamp))
            }
        }
        // The header, the banners and the composer read the room: a change to
        // what they draw of it (`RoomChatFace`) redraws them, never the rows
        // (§0), and an occupant's presence -- the members page's -- nothing.
        // Compared once the change is made, on the next turn.
        roomChange = room.map { room in
            room.objectWillChange
                .receive(on: DispatchQueue.main)
                .map { [weak room] _ in room?.chatFace }
                .prepend(room.chatFace)
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in self?.objectWillChange.send() }
        }
        // The pins, the selection and the readers mark the rows, the search takes the bars: the page draws them again.
        marksChange = [pins.objectWillChange, selection.objectWillChange, search.objectWillChange].map {
            $0.sink { [weak self] _ in self?.objectWillChange.send() }
        } + [
            pins.$pins.combineLatest(pins.$shared).sink { [weak self] own, shared in
                self?.marks.set(pinned: Set((own + shared).compactMap(TackyMessageKey.init)))
            },
            selection.$picked.sink { [weak self] picked in self?.marks.set(picked: picked.isEmpty ? nil : Set(picked.keys)) },
            search.$marked.sink { [weak self] marked in self?.marks.set(searchMark: marked) },
            // a pin for both or for everyone is a line among the rows: set or taken away, they are laid out again
            pins.$shared.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.rebuildItems() }
        ]
        search.show = { [weak self] stamp in self?.goto(timestamp: stamp) }
        if let room {
            // The nick they marked under, else the room's name for their real JID.
            readers.name = { [weak room] reader in
                guard reader.nick.isEmpty, !reader.realJid.isEmpty, let room else { return ChatReadersModel.plainName(reader) }
                return room.displayName(ofJID: reader.realJid)
            }
        } else {
            // A 1:1 chat's one reader is the peer: the name its header shows.
            readers.name = { [weak self] reader in
                self?.peerDisplayName ?? ChatReadersModel.plainName(reader)
            }
        }
        marksChange.append(readers.$readers.sink { [weak self] list in
            guard let self else { return }
            marks.set(readers: list)
            objectWillChange.send()
        })
        pins.onError = { [weak self] text in self?.lastError = text }
        disappearing.onError = { [weak self] text in self?.lastError = text }
        // The header's menu and the Send button's read the schedule: its changes redraw them.
        scheduleChange = schedule.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // The header and its menu read the timer.
        disappearingChange = disappearing.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // The header reads the peer's line: its changes redraw it.
        presenceChange = peerPresence.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // a block list already heard says at once whether the composer is open, so it can take the keys as the chat comes in
        if isGroupChat || isSelfChat {
            canSend = true
        } else if let blocked = appEnv.blockedJIDs[owner] {
            isBlocked = blocked.contains(chatJID)
            canSend = !isBlocked
        }
    }

    deinit {
        uploadsTask?.cancel()
        eventsTask?.cancel()
        highlightTask?.cancel()
        typingTask?.cancel()
        peerTypingTask?.cancel()
    }

    // MARK: - Derived

    /// The rows as the list draws them: `items` with the pins and the check
    /// circles, the same array until one of them changes (`ChatRowMarks`).
    var markedItems: [ChatScreenItem] { marks.rows }

    /// The pinned rows the window holds, by key, for the pinned bar.
    var pinnedRows: [TackyMessageKey: TackyMessage] { marks.pinnedRows }

    /// Whether the server bounced our newest send as a stranger's
    /// (ChatPresenceGate.swift): the window scanned once per change, not
    /// on every redraw of the page.
    var strangerBounced: Bool {
        if let bouncedMemo { return bouncedMemo }
        let bounced = ChatPresenceGateState.strangerBounced(messages)
        bouncedMemo = bounced
        return bounced
    }

    /// The gate's standing: the chat row's, else the roster's.
    var subscriptionStanding: ChatPresenceGateState.Standing? {
        entry.map { ChatPresenceGateState.Standing(subscription: $0.subscription, ask: $0.ask) } ?? rosterStanding
    }

    var isSelfChat: Bool {
        !isGroupChat && (peer == owner || entry?.selfChat == true)
    }

    /// The 1:1 header's line: blocked, else typing, else the peer's
    /// presence line (ChatPeerPresence.swift); a room's is the room model's.
    var subtitle: String {
        isBlocked ? String(localized: "Chat.status.blocked") : peerPresence.subtitle
    }

    var title: String {
        if let room {
            return room.title
        }
        if isSelfChat {
            return String(localized: .chatsListSelfNotes)
        }
        return peerDisplayName ?? peer.localpart ?? peer.rawValue
    }

    /// OMEMO is offered in a 1:1 with a person, not with a domain or oneself;
    /// a room's is the room model's (`RoomViewModel.setEncryption`).
    var supportsOMEMO: Bool {
        !isGroupChat && peer.localpart != nil && !isSelfChat
    }

    var isMuted: Bool {
        if let roomNotificationMode { return roomNotificationMode == .none }
        return entry?.isMuted() ?? appEnv.isMuted(account: owner, jid: chatJID)
    }

    /// A room's level, as its row says (mentions only is not muted); nil for a 1:1 chat.
    var roomNotificationMode: RoomPresentation.NotificationMode? {
        guard isGroupChat, let entry else { return nil }
        return RoomPresentation.NotificationMode(entry: entry)
    }

    var isPinned: Bool {
        (entry?.pinned ?? 0) > 0
    }

    /// The composer padlock's state, `nil` until known or where OMEMO is not offered.
    var encryptionSwitch: Bool? {
        if let room {
            guard let status = room.state.omemo, status.eligible else { return nil }
            return status.enabled
        }
        return supportsOMEMO ? omemoEnabled : nil
    }

    /// A MUX channel is always encrypted: the service refuses a clear message and libtacky the switch.
    var isEncryptionFixed: Bool {
        room?.state.omemo?.channel == true
    }

    /// What the line under the header says; `nil` for a chat without OMEMO.
    var securityState: ChatSecurityState? {
        guard supportsOMEMO else { return nil }
        return ChatSecurityState(enabled: omemoEnabled, devices: omemoDevices)
    }

    var canAttach: Bool {
        !isBlocked && (try? appEnv.attachmentService()) != nil
    }

    // MARK: - Lifecycle

    /// A screen holds the chat and shows it. The first opens it; another,
    /// or the same one after the pane kept it, only shows what is open.
    func start() async {
        attach()
        await openIfNeeded()
    }

    /// `start`'s first half, at once: the screen counted and shown before
    /// anything is awaited, so its `cover` or `stop` cannot come first.
    func attach() {
        screens += 1
        isActive = true
        show()
    }

    /// `start`'s second half: the subscription and the first page, unless
    /// the chat is open already or every screen went meanwhile.
    func openIfNeeded() async {
        guard isActive, eventsTask == nil else { return }

        do {
            let runtime = try appEnv.xmppRuntime()
            self.runtime = runtime
            isOnline = await runtime.state(for: owner).permitsOnlineActions
            updateCanSend()
            if !isGroupChat { peerPresence.start(api: runtime.api, connected: isOnline) }

            let owner = owner
            let chatJID = chatJID
            let events = await runtime.events { ChatViewModel.wants($0, owner: owner, chatJID: chatJID) }
            let task = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    await self?.handle(event)
                }
            }
            // Stopped, or started again, while subscribing: this start ends here.
            guard isActive, eventsTask == nil else {
                task.cancel()
                return
            }
            eventsTask = task
            observeLifecycle()
            pins.isSecret = { [weak self] in self?.isSecretChat ?? false }
            pins.canShare = { [weak self] in self?.canPinShared ?? false }
            observeDraft()
            await refreshBlocking()
            // the first page goes before the rest is asked: each of those waits for its own answer.
            // a catch-up is known before it: a page landing first would read the rows its holes hide
            let underCatchup = await learnCatchup(runtime)
            open(underCatchup: underCatchup)
            if landingTimestamp > 0 {
                goto(timestamp: landingTimestamp, newestOnMiss: true)
                landingTimestamp = 0
            }
            await observeUploads()
            await pins.start(api: runtime.api, sync: appEnv.sync, runtime: runtime)
            await readers.start(api: runtime.api, runtime: runtime)
            Task { [weak self] in await self?.sendAs.start(runtime: runtime) }
            if !isGroupChat, !isSelfChat, !chatJID.contains("/") {
                Task { [weak self] in await self?.contactRequest.start(runtime: runtime) }
            }
            if let room {
                // Not once the screen went, nor twice for one stay: a start
                // landing after `stop` left the room listening for good.
                // Its own task, so the room's reads do not hold the history.
                Task { [weak self] in
                    guard let self, isActive, !holdsRoom else { return }
                    holdsRoom = true
                    await room.start()
                }
            }
            Task { [weak self] in
                // Not once the screen went: its stop has passed.
                guard let self, isActive else { return }
                await schedule.start(runtime: runtime)
            }
            Task { [weak self] in
                guard let self, isActive, !isSecretChat else { return }
                await disappearing.start(runtime: runtime)
            }

            await refreshEntryIfNeeded()
            await reopenIfClosed()
            await refreshOMEMO()
            await refreshPeerDisplayName()
        } catch {
            setError(error, operation: "start")
        }
    }

    /// A screen of the chat is on top again (the page pushed over it went
    /// back): the chat is read from here on. Nothing is read again: the
    /// events kept the window while it was covered.
    func show() {
        shownScreens += 1
        guard !isVisible else { return }
        isVisible = true
        marks.set(counting: appEnv.privacySettings.isOn(.sendChatMarkers))
        draftSync.setOpenChat(acc: owner.rawValue, jid: chatJID)
        markReadIfReading()
    }

    /// A page was pushed over the screen (the contact's, the members, the
    /// encryption's), or the screen is going: the chat is no longer read,
    /// the draft is published at once (NOTIFY.md §3) and the composer's
    /// chat state closed. The window, the events and the pages in flight
    /// stay, for the way back.
    func cover() {
        shownScreens = max(shownScreens - 1, 0)
        if shownScreens == 0 { hide() }
    }

    private func hide() {
        guard isVisible else { return }
        isVisible = false
        draftSync.setOpenChat(acc: nil, jid: nil)
        draftSync.flushAll()
        typingTask?.cancel()
        typingTask = nil
        if composingSent, let api = try? appEnv.api() {
            composingSent = false
            Task { await api.messageChatState(owner.rawValue, chat: chatJID, state: "inactive") }
        }
        if markedRead > 0 { dropNewMessages() }
    }

    /// A screen of the chat went for good (popped, or replaced in the pane):
    /// with the last one, unless the pane keeps the chat, it closes.
    func stop() {
        screens = max(screens - 1, 0)
        guard screens == 0, !heldByPane else { return }
        close()
    }

    /// The wide window's pane took the chat (`ChatPane.show`).
    func holdInPane() {
        heldByPane = true
    }

    /// The pane let the chat go: closed unless a screen still holds it.
    func releaseFromPane() {
        heldByPane = false
        if screens == 0 { close() }
    }

    /// The chat closed: the subscriptions end, the pages in flight are
    /// cancelled, and what `cover` does.
    private func close() {
        shownScreens = 0
        hide()
        if holdsRoom {
            holdsRoom = false
            room?.stop()
        }
        pins.stop()
        if let draftListener {
            appEnv.sync.forget(draftListener)
            self.draftListener = nil
        }
        readers.stop()
        sendAs.stop()
        contactRequest.stop()
        audio.stop()
        selection.clear()
        schedule.stop()
        disappearing.stop()
        isActive = false
        cancelAll()
        // Nobody is listening for the chat state that would end it.
        peerTypingTask?.cancel()
        peerTypingTask = nil
        peerPresence.stop()
        eventsTask?.cancel()
        eventsTask = nil
        uploadsTask?.cancel()
        uploadsTask = nil
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        lifecycleObservers.removeAll()
    }

    func clearLastError() {
        lastError = nil
    }

    /// The list is at its newest row (or left it): reading and forward paging hang on this.
    func setAtBottom(_ atBottom: Bool) {
        guard isAtBottom != atBottom else { return }
        isAtBottom = atBottom
        if atBottom {
            if !atTail { loadNewer() }
            markReadIfReading()
        }
    }

    private func observeLifecycle() {
        let center = NotificationCenter.default
        lifecycleObservers = [
            // The messages opened again after a stay away (the screen kept):
            // the window's tail is read again, as after a catch-up.
            center.addObserver(forName: .appMessagesReopened, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reconcile()
                }
            },
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isAppActive = false
                    self?.draftSync.flushAll()
                }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isAppActive = false
                    self?.draftSync.flushAll()
                }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isAppActive = true
                    self?.markReadIfReading()
                }
            }
        ]
    }

    // MARK: - History paging (history.ts)

    /// Show the chat from its newest page: what was out is cancelled and
    /// everything learnt (the tail, the watermark, the failures) goes with it.
    /// `underCatchup`: a catch-up covers the chat, so the page is drawn under it.
    private func open(underCatchup: Bool = false) {
        cancelAll()
        readerPlace = nil
        highlightTask?.cancel()
        highlightedTimestamp = nil
        failed.removeAll()
        tailTimestamp = 0
        synced = 0
        markedRead = 0
        messages = []
        atTail = true
        catchupBusy = underCatchup
        heldTicks.removeAll()
        olderExhausted = false
        historyError = nil
        visit &+= 1
        mentions = ChatMentions()
        shownRows = []
        firstUnread = nil
        readPoint = nil
        visitReadPoint = nil
        soughtReadPoint = false
        jumpedThisVisit = false
        holdsReading = false
        readingHeldForCatchup = false
        drawnUnderCatchup = false
        refilling = false
        rebuildItems()
        guard let api = try? appEnv.api() else { return }
        // Re-fires `conn State`, so a window opened after the account came up learns it is online.
        Task { await api.connPull(owner.rawValue, event: "State") }
        let acc = owner.rawValue
        let chat = chatJID
        Task { await api.messagePullTail(acc, chat: chat) }
        issue(.initial)
        askReadPoint()
        seekMentions()
    }

    /// Page back from the oldest row, unless that direction failed or is out.
    func loadOlder() {
        guard !messages.isEmpty, !failed.contains(.old) else { return }
        issue(.old)
    }

    /// Page forward from the newest row; nothing to do while at the tail.
    func loadNewer() {
        guard !messages.isEmpty, !atTail else { return }
        issue(.new)
    }

    /// Ask the failed directions again: the pill's Retry and every reconnect.
    func retry() {
        let failed = self.failed
        if failed.contains(.initial) { issue(.initial) }
        guard !messages.isEmpty else { return }
        if failed.contains(.old) { issue(.old) }
        if failed.contains(.new) { issue(.new) }
    }

    /// Back to the newest page, after a jump left the tail behind.
    func resetToBottom() {
        cancelAll()
        // The newest rows asked for: the visit's line takes the reader
        // nowhere now, and reading waits for no catch-up's read again.
        visitReadPoint = nil
        if readingHeldForCatchup {
            readingHeldForCatchup = false
            holdsReading = false
        }
        messages = []
        synced = 0
        atTail = false
        olderExhausted = false
        rebuildItems()
        issue(.initial)
    }

    /// Land on the message a row answers; a row with no `reply_id` goes nowhere.
    func gotoReply(_ message: TackyMessage) {
        guard !message.replyID.isEmpty else { return }
        visitReadPoint = nil
        jumpedThisVisit = true
        // A quoted row already in the window needs no page.
        if message.replyToTimestamp > 0, ChatScreenLayout.index(of: message.replyToTimestamp, in: messages) != nil {
            announce(anchor: message.replyToTimestamp)
            return
        }
        guard let api = try? appEnv.api() else { return }
        // The jump is the newer instruction, so every other direction yields.
        cancelAll()
        let covered = catchupBusy
        let gen = begin(.goto)
        let tag = self.tag(.goto)
        inflightTasks[.goto] = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await api.messageGotoReply(
                    owner.rawValue, chat: chatJID, replyID: message.replyID, replyTo: message.replyTo, limit: ChatViewModel.pageSize, tag: tag
                )
                guard inflight[.goto] == gen else { return }
                finish(.goto)
                let anchor = result.anchor
                if anchor > 0, ChatScreenLayout.index(of: anchor, in: messages) == nil {
                    // A goto slice may not reach the tail, so it is not claimed.
                    messages = []
                    synced = 0
                    atTail = false
                    olderExhausted = false
                    apply(result.messages)
                    noteDrawn(covered: covered)
                } else {
                    settleCatchupHold()
                }
                announce(anchor: anchor)
            } catch {
                guard inflight[.goto] == gen else { return }
                finish(.goto)
                setError(error, operation: "message.gotoReply")
                settleCatchupHold()
            }
        }
    }

    /// Land on the message stored at `timestamp` (a search hit), the page
    /// around it read with `message goto` when the window does not hold it.
    /// At the screen's opening the jump cancels the newest page's load, so
    /// `newestOnMiss` asks for that page again when the jump fails or finds
    /// nothing; the chat would be left empty otherwise.
    func goto(timestamp: Int64, newestOnMiss: Bool = false) {
        guard timestamp > 0 else { return }
        visitReadPoint = nil
        jumpedThisVisit = true
        if ChatScreenLayout.index(of: timestamp, in: messages) != nil {
            announce(anchor: timestamp)
            return
        }
        jump(to: timestamp, newestOnMiss: newestOnMiss) { [weak self] in self?.announce(anchor: $0) }
    }

    /// `landed` hears the row the page was read around, 0 when there is none.
    private func jump(to timestamp: Int64, newestOnMiss: Bool, landed: @escaping (Int64) -> Void) {
        guard let api = try? appEnv.api() else {
            landed(0)
            return
        }
        // The jump is the newer instruction, so every other direction yields.
        cancelAll()
        let covered = catchupBusy
        let gen = begin(.goto)
        let tag = self.tag(.goto)
        inflightTasks[.goto] = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await api.messageGoto(
                    owner.rawValue, chat: chatJID, date: timestamp, limit: ChatViewModel.pageSize, tag: tag
                )
                guard inflight[.goto] == gen else { return }
                finish(.goto)
                let anchor = result.anchor
                if anchor == 0, newestOnMiss, messages.isEmpty {
                    issue(.initial)
                    return
                }
                if anchor > 0, ChatScreenLayout.index(of: anchor, in: messages) == nil {
                    // A goto slice may not reach the tail, so it is not claimed.
                    messages = []
                    synced = 0
                    atTail = false
                    olderExhausted = false
                    apply(result.messages)
                    noteDrawn(covered: covered)
                } else {
                    settleCatchupHold()
                }
                landed(anchor)
            } catch {
                guard inflight[.goto] == gen else { return }
                finish(.goto)
                setError(error, operation: "message.goto")
                if newestOnMiss, messages.isEmpty { issue(.initial) }
                settleCatchupHold()
                landed(0)
            }
        }
    }

    private func tag(_ direction: HistoryDirection) -> String {
        "\(chatJID)/\(direction.rawValue)"
    }

    private func issue(_ direction: HistoryDirection) {
        guard direction != .goto, inflight[direction] == nil, let api = try? appEnv.api() else { return }
        clearFailure(direction)
        var before: Int64?
        var after: Int64?
        var limit = ChatViewModel.pageSize
        switch direction {
        case .old:
            before = messages.first?.timestamp

        case .new:
            after = messages.last?.timestamp

        case .catchup:
            after = synced
            catchupAfter = synced

        case .fresh:
            guard let oldest = messages.first?.timestamp else { return }
            after = oldest - 1
            // The whole window, and a page more for what came since (or
            // what a catch-up brought into it, `refill`).
            limit = messages.count + max(ChatViewModel.pageSize, min(freshExtra, ChatViewModel.refillCap))
            freshLimit = limit
            landedDuringFresh.removeAll()

        default:
            break
        }
        let gen = begin(direction)
        let tag = self.tag(direction)
        let covered = catchupBusy
        inflightTasks[direction] = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await api.messageHistory(
                    owner.rawValue, chat: chatJID, limit: limit, tag: tag, before: before, after: after
                )
                guard inflight[direction] == gen else { return } // cancelled, or another open
                finish(direction)
                landed(direction, page: page, covered: covered)
            } catch {
                guard inflight[direction] == gen else { return }
                fail(direction, error: error)
            }
        }
    }

    private func landed(_ direction: HistoryDirection, page: [TackyMessage], covered: Bool = false) {
        if direction == .fresh {
            swapIn(page)
            return
        }
        let before = messages.count
        if direction == .catchup {
            // A reconcile page that stops short of the tail has a hole after
            // it; appending it would walk the reader into old history
            // without going live. The window is at the tail and may hold
            // rows that landed live above that hole: at the newest row the
            // reader follows the chat, so it starts over from the newest
            // page; a reader up in the history stays where they are.
            let newest = page.map(\.timestamp).max() ?? 0
            if !page.isEmpty, newest != tailTimestamp {
                if isAtBottom {
                    resetToBottom()
                } else {
                    appendShortOfTail(page)
                }
                return
            }
        }
        apply(page)
        let added = messages.count - before
        switch direction {
        case .initial:
            atTail = true
            olderExhausted = false
            noteDrawn(covered: covered)
            placeNewMessages()

        case .old where added == 0:
            olderExhausted = true

        case .new where page.count < ChatViewModel.pageSize || (tailTimestamp > 0 && newestTimestamp >= tailTimestamp):
            atTail = true

        default:
            break
        }
        markReadIfReading()
    }

    /// A catch-up page short of the tail, for a reader off the newest row
    /// (the phone unlocked after more than a page came): the rows that
    /// landed live above the hole leave, the page goes in under the rest,
    /// and the window no longer holds the tail, so paging forward from its
    /// end brings what follows in order. The rows the reader is on stay,
    /// and so does the reader.
    private func appendShortOfTail(_ page: [TackyMessage]) {
        let vouched = messages.filter { $0.timestamp <= catchupAfter }
        if vouched.count != messages.count {
            messages = vouched
            rebuildItems()
        }
        apply(page)
        atTail = false
    }

    /// A window-drawing page landed: one asked or answered while a catch-up
    /// covered the chat is read again once the run is over -- at once when
    /// it is over already.
    private func noteDrawn(covered: Bool) {
        guard covered || catchupBusy else {
            settleCatchupHold()
            return
        }
        drawnUnderCatchup = true
        if !catchupBusy { refill(more: 0) }
    }

    /// A jump or a plain page landed, or failed, where the read again was
    /// due: the one a jump put off is asked now, and reading held for one
    /// that was cancelled counts with the window as it is.
    private func settleCatchupHold() {
        guard !catchupBusy, !refilling, inflight[.goto] == nil else { return }
        if drawnUnderCatchup, !messages.isEmpty {
            refill(more: 0)
            return
        }
        drawnUnderCatchup = false
        releaseHeldReading()
    }

    /// A catch-up that covered the chat's drawing is over (HANDBOOK,
    /// `message history`): the window is read again from its oldest row,
    /// as much as it held and what the run brought, which fills the holes
    /// the drawing spanned. Not while a jump is out: its landing asks again.
    private func refill(more: Int, upTo ceiling: Int64? = nil) {
        guard inflight[.goto] == nil else { return }
        drawnUnderCatchup = false
        guard !messages.isEmpty else {
            refilled()
            return
        }
        cancel(.fresh)
        refilling = true
        refillCeiling = ceiling
        freshExtra = more
        issue(.fresh)
        freshExtra = 0
    }

    /// The window read again after the catch-up its drawing was under. The
    /// unread rows the run filled in from under the line come above it: the
    /// line goes over the first of them, and a reader still where the
    /// opening put them (on the line, or at the newest row) is taken up to
    /// it. Then reading counts, and the tail is checked as after any
    /// catch-up.
    private func refilled() {
        refilling = false
        refillCeiling = nil
        if let point = visitReadPoint, inflight[.goto] == nil,
           let first = ChatScreenLayout.firstUnread(in: messages, after: point), first != firstUnread {
            let unmoved = readerIsWhereTheOpeningPutThem
            firstUnread = first
            rebuildItems()
            if unmoved { landOnNewMessages() }
        }
        reconcile()
        if readingHeldForCatchup {
            readingHeldForCatchup = false
            settleReading()
        } else {
            // reading was not held: the rows the read brought to the tail are read as `swapIn` reads them
            markReadIfReading()
        }
    }

    /// The reader has not moved the list since the opening landed it: it
    /// is at the newest row, or the line (or the row under it) is under
    /// the top edge.
    private var readerIsWhereTheOpeningPutThem: Bool {
        guard let place = readerPlace else { return true }
        if place.id == ChatScreenItem.newMessagesID { return true }
        return firstUnread.map { place.id == ChatScreenItem.messageID($0) } ?? false
    }

    /// Whether a catch-up covers the chat as it opens: the runtime's word
    /// for a `<CatchupStarted>` that came before the screen listened, the
    /// screen's own for a bracket heard while it was asked. Asked before
    /// the first page, which is then drawn under it (`open(underCatchup:)`).
    private func learnCatchup(_ runtime: XMPPRuntime) async -> Bool {
        let heard = catchupEvents
        let running = await runtime.isCatchingUp(owner, chat: chatJID)
        return heard == catchupEvents ? running : catchupBusy
    }

    private func announce(anchor: Int64) {
        guard anchor > 0 else { return }
        highlightTask?.cancel()
        highlightedTimestamp = anchor
        rebuildItems()
        scrollToken &+= 1
        scrollRequest = ChatScrollRequest(id: ChatScreenItem.messageID(anchor), token: scrollToken)
        highlightTask = Task { [weak self] in
            try? await Task.sleep(for: ChatViewModel.highlightDuration)
            guard !Task.isCancelled, let self else { return }
            highlightedTimestamp = nil
            rebuildItems()
        }
    }

    private func begin(_ direction: HistoryDirection) -> UInt64 {
        generation &+= 1
        inflight[direction] = generation
        syncLoading()
        return generation
    }

    private func finish(_ direction: HistoryDirection) {
        inflight[direction] = nil
        clearFailure(direction)
        syncLoading()
    }

    /// An errored page is as gone as a lost one: the direction is marked
    /// failed (not "loaded nothing"), and only the backward ones say why.
    private func fail(_ direction: HistoryDirection, error: any Error) {
        inflight[direction] = nil
        failed.insert(direction)
        let why = XMPPError.from(error).message
        appEnv.logChatError(operation: "message.history.\(direction.rawValue)", owner: owner, dialog: peer, error: error)
        if direction == .initial || direction == .old {
            historyError = why.isEmpty ? String(localized: .chatsListErrorTitle) : why
        }
        syncLoading()
        // The read again failed: the line and reading go on with the window as it is.
        if direction == .fresh, refilling { refilled() }
    }

    private func clearFailure(_ direction: HistoryDirection) {
        if failed.remove(direction) != nil, failed.isEmpty, historyError != nil {
            historyError = nil
        }
    }

    /// Only a request the backend actually has is worth a `cancel`.
    private func cancel(_ direction: HistoryDirection) {
        if inflight[direction] != nil, let api = try? appEnv.api() {
            let tag = self.tag(direction)
            let acc = owner.rawValue
            Task { await api.messageCancel(acc, tag: tag) }
        }
        inflightTasks.removeValue(forKey: direction)?.cancel()
        inflight[direction] = nil
        if direction == .fresh {
            refilling = false
            refillCeiling = nil
        }
        clearFailure(direction)
    }

    private func cancelAll() {
        for direction in HistoryDirection.allCases {
            cancel(direction)
        }
        // the page around the read point was cancelled with the rest: no line this visit
        if soughtReadPoint, readPoint != nil {
            readPoint = nil
            visitReadPoint = nil
            holdsReading = false
        }
        syncLoading()
    }

    private func syncLoading() {
        let initial = inflight[.initial] != nil
        let older = inflight[.old] != nil
        if isInitialLoading != (initial && messages.isEmpty) { isInitialLoading = initial && messages.isEmpty }
        if isLoadingOlder != (initial || older) { isLoadingOlder = initial || older }
    }

    private var newestTimestamp: Int64 {
        messages.last?.timestamp ?? 0
    }

    /// Catch-up stores without `New`, so a window at the tail checks itself
    /// against the pushed tail from the newest row the store vouched for
    /// (`synced`): a row that landed live mid-sync sits above whatever the
    /// sync brought in, and is not where the gap ends. A window off the
    /// tail needs nothing.
    private func reconcile() {
        guard atTail else { return }
        guard inflight[.new] == nil, inflight[.catchup] == nil else { return }
        guard !messages.isEmpty, synced > 0 else {
            issue(.initial) // upserts over rows that landed live
            return
        }
        if tailTimestamp > 0, synced == tailTimestamp { return }
        issue(.catchup)
    }

    // MARK: - The rows

    /// Upsert a batch: a row already shown is replaced, a new one sorted in.
    /// `vouched`: the rows came from the store (a page), or landed live with
    /// no catch-up bracket open, when the store is in step with the archive;
    /// either moves `synced`. A live row during a bracket is neither.
    private func apply(_ batch: [TackyMessage], vouched: Bool = true) {
        guard !batch.isEmpty else { return }
        // One row already shown, reported again (`Edited`, a page racing a
        // `New`): patched in place.
        if batch.count == 1, let message = batch.first, let at = ChatScreenLayout.index(of: message.timestamp, in: messages) {
            if replaceRow(at: at, with: message) { autoFetch(batch) }
            return
        }
        // One row newer than all: the live `New`, appended with only the row before it redrawn.
        if batch.count == 1, let message = batch.first, let last = messages.last, message.timestamp > last.timestamp {
            messages.append(message)
            if vouched { synced = max(synced, message.timestamp) }
            if inflight[.fresh] != nil { landedDuringFresh.insert(message.timestamp) }
            var rows = items
            if ChatScreenLayout.appendLast(
                of: messages, to: &rows, isGroupChat: isGroupChat, highlightedTimestamp: highlightedTimestamp, firstUnread: firstUnread
            ) {
                items = rows
            } else {
                rebuildItems()
            }
            autoFetch(batch)
            return
        }
        var rows = messages
        var changed = false
        let freshOut = inflight[.fresh] != nil
        for message in batch where message.timestamp > 0 {
            switch ChatScreenLayout.insert(message, into: &rows) {
            case .inserted:
                if vouched { synced = max(synced, message.timestamp) }
                if freshOut { landedDuringFresh.insert(message.timestamp) }
                changed = true

            case .replaced:
                changed = true

            case .unchanged:
                break
            }
        }
        guard changed else { return }
        messages = rows
        rebuildItems()
        autoFetch(batch)
    }

    /// The autofetch policy (Settings → Attachments) for rows just drawn or
    /// just arrived: AttachmentService decides per attachment -- own sends
    /// always, a contact's under the switch, the network's size cap for all.
    private func autoFetch(_ batch: [TackyMessage]) {
        let withFiles = batch.filter { !$0.attachments.isEmpty && !$0.retracted }
        guard !withFiles.isEmpty, !isBlocked, let service = try? appEnv.attachmentService() else { return }
        let account = owner
        let chat = peer
        let isContact = Self.autoFetchesAsContact(entry)
        Task {
            for message in withFiles {
                await service.autoFetchIfAllowed(message, account: account, chat: chat, isContact: isContact)
            }
        }
    }

    /// Whether the autofetch switch treats the chat as a contact's: a
    /// roster item only. libtacky never takes a room's occupant for a
    /// contact (HANDBOOK, `http download -auto`), and refused every room
    /// picture this asked it to fetch as one.
    nonisolated static func autoFetchesAsContact(_ entry: ChatEntry?) -> Bool {
        entry?.source == "roster"
    }

    /// A day's run of unreadable messages comes as `New`/`Edited` whenever a
    /// catch-up or a page back counts more into it, wherever it sits. Only
    /// one inside the window -- between its oldest and newest rows, or newer
    /// than all of them while the window holds the tail -- is drawn: one
    /// above the oldest row would become the cursor of the next older page
    /// and skip every row between. One already shown is always updated.
    /// Every other row passes (anotherim-js state/history.ts `#runFits`).
    private func runFits(_ message: TackyMessage) -> Bool {
        guard message.isUnreadableRun else { return true }
        if ChatScreenLayout.index(of: message.timestamp, in: messages) != nil { return true }
        guard let oldest = messages.first?.timestamp else { return atTail }
        if message.timestamp < oldest { return false }
        return message.timestamp <= newestTimestamp || atTail
    }

    /// A row gone with no tombstone (`message Removed`), and from the selection.
    private func removeRow(_ timestamp: Int64) {
        selection.drop { $0.timestamp == timestamp }
        guard let at = ChatScreenLayout.index(of: timestamp, in: messages) else { return }
        messages.remove(at: at)
        rebuildItems()
    }

    /// Rows deleted from this device go by their row ids, any number at once,
    /// with one rebuild of the list.
    private func removeRows(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        selection.drop { ids.contains($0.rowID) }
        let before = messages.count
        messages.removeAll { !$0.rowID.isEmpty && ids.contains($0.rowID) }
        if messages.count != before { rebuildItems() }
    }

    /// A read tick alone during a catch-up is held (`heldTicks`); any other
    /// status goes at once, and a newer tick wins over one held.
    private func holdsTick(_ timestamp: Int64, _ remoteStatus: String?, alone: Bool) -> Bool {
        guard let remoteStatus else { return false }
        if catchupBusy, alone {
            heldTicks[timestamp] = remoteStatus
            return true
        }
        heldTicks[timestamp] = nil
        return false
    }

    /// The catch-up bracket closed, or the session it was in ended: the
    /// ticks it held land, and the next tick is not held.
    private func endCatchup() {
        releaseTicks()
        catchupBusy = false
    }

    private func catchupStarted() {
        catchupEvents &+= 1
        catchupBusy = true
    }

    /// The bracket closed: the window drawn under it is read again, else
    /// its tail is checked against the pushed one.
    private func catchupDone(count: Int, ownRun: Bool) {
        catchupEvents &+= 1
        endCatchup()
        seekMentions()
        if drawnUnderCatchup {
            refill(more: count)
        } else if ownRun, count > 0, !messages.isEmpty, inflight[.goto] == nil {
            // a room's walk fills the span under its peek in a bracket of its own, after the window may have been drawn
            refill(more: count, upTo: newestTimestamp)
        } else {
            reconcile()
        }
    }

    /// Reading held for a catch-up that a drop cut off: nothing fills the
    /// holes this session, so the chat is read as it is drawn.
    private func releaseHeldReading() {
        guard readingHeldForCatchup else { return }
        readingHeldForCatchup = false
        releaseReading()
    }

    /// The ticks held through a catch-up (`heldTicks`), in one redraw.
    private func releaseTicks() {
        guard !heldTicks.isEmpty else { return }
        let held = heldTicks
        heldTicks.removeAll()
        var rows = messages
        var changed = false
        for (index, message) in rows.enumerated() {
            guard let remote = held[message.timestamp], message.remoteStatus != remote else { continue }
            rows[index] = message.patched { $0["remote_status"] = .string(remote) }
            changed = true
        }
        guard changed else { return }
        messages = rows
        rebuildItems()
    }

    private func patchRow(_ timestamp: Int64, _ mutate: (inout [String: JSONValue]) -> Void) {
        guard let at = ChatScreenLayout.index(of: timestamp, in: messages) else { return }
        replaceRow(at: at, with: messages[at].patched(mutate))
    }

    /// A row's new report, in its place. A status, a reaction, a retraction
    /// or an edit leaves the rows around it as they were drawn, so only its
    /// own list row is redrawn, not the window; anything that could move
    /// the day or the author's run rebuilds the list. Answers whether
    /// anything changed.
    @discardableResult
    private func replaceRow(at index: Int, with message: TackyMessage) -> Bool {
        let old = messages[index]
        guard old != message else { return false }
        messages[index] = message
        guard ChatScreenLayout.drawsAlone(old, message, isGroupChat: isGroupChat),
              let itemIndex = itemIndex(of: message.timestamp, from: index)
        else {
            rebuildItems()
            return true
        }
        var rows = items
        rows[itemIndex] = ChatScreenLayout.item(
            at: index, in: messages, isGroupChat: isGroupChat, highlightedTimestamp: highlightedTimestamp, firstUnread: firstUnread
        )
        items = rows
        return true
    }

    /// Where the row of `timestamp`, `messages[index]`, is in `items`: at
    /// `index` plus the day separators above it, so a short walk from there.
    private func itemIndex(of timestamp: Int64, from index: Int) -> Int? {
        var at = index
        while at < items.endIndex {
            if items[at].rowTimestamp == timestamp { return at }
            at += 1
        }
        return nil
    }

    /// The server acknowledged a pending send. When it stored the message
    /// under a new stamp the row is re-keyed and re-sorted, the only event
    /// that moves one.
    private func confirmed(_ timestamp: Int64, moved: Int64, serverStatus: String) {
        guard let at = ChatScreenLayout.index(of: timestamp, in: messages) else { return }
        if isGroupChat { rereadEcho(moved == 0 ? timestamp : moved) }
        if moved == 0 || moved == timestamp {
            patchRow(timestamp) { $0["server_status"] = .string(serverStatus) }
            return
        }
        let row = messages[at].patched {
            $0["timestamp"] = .number(Double(moved))
            $0["server_status"] = .string(serverStatus)
        }
        var rows = messages
        rows.remove(at: at)
        _ = ChatScreenLayout.insert(row, into: &rows)
        messages = rows
        rebuildItems()
    }

    // the room's echo gave our row its stanza-id, which confirmed does not carry
    private func rereadEcho(_ timestamp: Int64) {
        guard let api = try? appEnv.api() else { return }
        let visit = visit
        let acc = owner.rawValue
        let chat = chatJID
        let tag = "\(chatJID)/echo"
        Task { [weak self] in
            let page = try? await api.messageHistory(acc, chat: chat, limit: 1, tag: tag, after: timestamp - 1)
            guard let self, self.visit == visit, let row = page?.first, row.timestamp == timestamp,
                  ChatScreenLayout.index(of: timestamp, in: messages) != nil
            else { return }
            apply([row])
        }
    }

    private func rebuildItems() {
        // the pins for both or for everyone are lines among the rows, where they were set (ChatPins.swift)
        let lines = pins.lines(among: messages)
        let rows = ChatScreenLayout.buildItems(
            lines.isEmpty ? messages : (messages + lines).sorted { $0.timestamp < $1.timestamp },
            isGroupChat: isGroupChat, highlightedTimestamp: highlightedTimestamp, firstUnread: firstUnread
        )
        if rows != items { items = rows }
    }

    // MARK: - New messages line (chat-view.ts `#newMark`)

    /// Where the chat was read up to before this visit, asked before
    /// anything in it is marked read. With rows unread past it the line
    /// goes over the first of them and the list lands on it; reading is
    /// held until then, or the page opened at its newest row would be read
    /// whole before the reader is taken up to the line.
    private func askReadPoint() {
        guard let api = try? appEnv.api() else { return }
        holdsReading = true
        let visit = visit
        let acc = owner.rawValue
        let chat = chatJID
        Task { [weak self] in
            let point = try? await api.messageReadPoint(acc, chat: chat)
            guard let self, self.visit == visit else { return }
            guard let point, point.unread > 0, point.timestamp > 0 else {
                releaseReading()
                return
            }
            readPoint = point.timestamp
            visitReadPoint = point.timestamp
            placeNewMessages()
        }
    }

    /// Once the read point and the newest page are both in. A page that
    /// stops short of the read point is left for the one around it, read
    /// once; if that brings nothing, the oldest unread row in the window
    /// is the first.
    private func placeNewMessages() {
        guard let readPoint, firstUnread == nil, inflight[.initial] == nil else { return }
        if jumpedThisVisit {
            self.readPoint = nil
            releaseReading()
            return
        }
        let reaches = messages.first.map { $0.timestamp <= readPoint } ?? true
        if !reaches, !olderExhausted, !soughtReadPoint {
            jump(to: readPoint, newestOnMiss: true) { [weak self] _ in self?.placeNewMessages() }
            soughtReadPoint = true
            return
        }
        self.readPoint = nil
        guard let first = ChatScreenLayout.firstUnread(in: messages, after: readPoint) else {
            releaseReading()
            return
        }
        firstUnread = first
        rebuildItems()
        landOnNewMessages()
        settleReading()
    }

    /// The list to the line, its top under the top edge.
    private func landOnNewMessages() {
        scrollToken &+= 1
        scrollRequest = ChatScrollRequest(id: ChatScreenItem.newMessagesID, position: .top, animated: false, token: scrollToken)
    }

    /// Reading counts once the list has had the time to land.
    private func settleReading() {
        let visit = visit
        Task { [weak self] in
            try? await Task.sleep(for: ChatViewModel.landingSettle)
            guard let self, self.visit == visit else { return }
            releaseReading()
        }
    }

    /// Unless the window was drawn under a catch-up still running: then
    /// reading waits for the window's read again (`refilled`).
    private func releaseReading() {
        if (catchupBusy && drawnUnderCatchup) || refilling {
            readingHeldForCatchup = true
            return
        }
        holdsReading = false
        dropShownMentions()
        markReadIfReading()
    }

    /// The line goes with the visit: the chat read and left, or answered.
    private func dropNewMessages() {
        visitReadPoint = nil
        guard firstUnread != nil else { return }
        firstUnread = nil
        rebuildItems()
    }

    /// The window read again where it stands, for `message Cleared`: the
    /// rows the store no longer has leave, the rest stay -- the pages loaded
    /// above the newest one included, which reopening the chat used to
    /// drop. An empty window is simply opened again.
    private func refreshWindow() {
        guard !messages.isEmpty else {
            open()
            return
        }
        cancel(.fresh)
        markedRead = 0
        issue(.fresh)
    }

    /// The `fresh` read: from the oldest row up, as much as the window held
    /// and more. A row it did not bring is gone from the store -- unless it
    /// sits past a full read's end, where the read did not look, or it
    /// landed live while the read was out.
    private func swapIn(_ page: [TackyMessage]) {
        let ceiling = refillCeiling ?? .max
        refillCeiling = nil
        let rows = page.filter { $0.timestamp > 0 && $0.timestamp <= ceiling }.sorted { $0.timestamp < $1.timestamp }
        let full = page.count >= freshLimit
        let top = rows.last?.timestamp ?? 0
        let read = Set(rows.map(\.timestamp))
        let landed = landedDuringFresh
        landedDuringFresh.removeAll()
        var window = rows
        for message in messages where !read.contains(message.timestamp) {
            if (full && message.timestamp > top) || landed.contains(message.timestamp) {
                window.append(message)
            }
        }
        window.sort { $0.timestamp < $1.timestamp }
        guard !window.isEmpty else {
            open()
            return
        }
        if window.first?.timestamp != messages.first?.timestamp { olderExhausted = false }
        messages = window
        synced = rows.isEmpty ? 0 : top
        rebuildItems()
        if refilling {
            refilled()
            return
        }
        settleCatchupHold()
        markReadIfReading()
    }

    // MARK: - Read markers (C12)

    /// Move the read point to the newest row whenever the chat is being
    /// read: visible, the app active, the list at its newest row. Forward
    /// only, never at or below the last one sent. `mark_displayed` is the
    /// wire half: XEP-0333's marker to the peer in a 1:1, the XEP-0490 read
    /// point in a room (as web's `chatMarkRead`), so other clients see the
    /// room read too. libtacky does not hold back a repeated 1:1 marker, so
    /// the first mark after the window opened asks for the stored watermark
    /// and sends nothing for a chat already read that far: opening a read
    /// chat again does not tell the peer again. The chat's delivered
    /// notifications are withdrawn by the list model on `message OwnRead`.
    func markReadIfReading() {
        guard isVisible, isAppActive, isAtBottom, atTail, !isBlocked, !holdsReading else { return }
        // libtacky 1.3 names the read point by a row's id, not its stamp
        guard let newest = messages.last(where: { !$0.rowID.isEmpty }) else { return }
        let timestamp = newest.timestamp
        let id = newest.rowID
        guard timestamp > 0, timestamp > markedRead, let api = try? appEnv.api() else { return }
        let checksStored = markedRead == 0
        markedRead = timestamp
        let acc = owner.rawValue
        let chat = chatJID
        Task {
            if checksStored, let stored = try? await api.messageOwnRead(acc, chat: chat), stored >= timestamp {
                return
            }
            await api.messageMarkOwnRead(acc, chat: chat, id: id)
            await api.messageMarkDisplayed(acc, chat: chat, id: id)
        }
        // Notifications name the chat by its bare JID (a room's without `?join`), as the list withdraws them.
        ChatNotificationWithdrawal.withdraw(account: owner, chat: peer.rawValue)
    }

    // MARK: - Composer

    /// A local edit of the composer: the draft rule and the typing state hear it.
    func setDraftText(_ text: String) {
        guard text != draftText else { return }
        // A backspace into an `@nick` takes the whole mention (§5.4).
        if let room, let collapsed = RoomMentions.collapsePartialMention(old: draftText, new: text, nicks: room.mentionNicks) {
            draftText = collapsed
            draftSync.onText(acc: owner.rawValue, jid: chatJID, text: collapsed)
            updateTypingState(collapsed)
            return
        }
        draftText = text
        draftSync.onText(acc: owner.rawValue, jid: chatJID, text: text)
        updateTypingState(text)
    }

    /// XEP-0085: `composing` on the first keystroke and not again while the
    /// words keep coming (§5.6; libtacky sends a stanza per call), `paused`
    /// after 3 s quiet (a keystroke after it composes again), `active` on an
    /// emptied field; the backend gates by `send_chat_states`.
    private func updateTypingState(_ text: String) {
        typingTask?.cancel()
        typingTask = nil
        guard canSend, !isSelfChat, let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if composingSent {
                composingSent = false
                Task { await api.messageChatState(acc, chat: chat, state: "active") }
            }
            return
        }
        if !composingSent {
            composingSent = true
            Task { await api.messageChatState(acc, chat: chat, state: "composing") }
        }
        typingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            composingSent = false
            await api.messageChatState(acc, chat: chat, state: "paused")
        }
    }

    /// The peer's `composing` shown for `peerTypingTimeout` at most, then
    /// read as a `paused` that did not come; a newer chat state cancels it.
    private func expirePeerTyping() {
        let timeout = peerTypingTimeout
        peerTypingTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self else { return }
            peerTypingTask = nil
            peerPresence.typingLapsed()
        }
    }

    /// Send the composer's words; `replyTo` makes it a XEP-0461 reply,
    /// `silent` sends it with no sound at the other end, `at` (microseconds)
    /// hands it to the chat's scheduler to send then (ChatSchedule.swift).
    /// Returns whether it went out (the composer clears itself then).
    func sendMessage(_ text: String, replyTo: TackyMessage? = nil, silent: Bool = false, at: Int64? = nil) async -> Bool {
        // In a room the mentions' offsets are counted on the body as the backend will send it.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = isGroupChat ? RoomMentions.xmlSafe(trimmed) : trimmed
        guard !body.isEmpty else { return false }
        guard canSend else {
            lastError = isBlocked ? String(localized: "Chat.Error.blocked") : String(localized: .omemoSyncSetupFailed)
            return false
        }
        if let room, !room.canSend {
            lastError = String(localized: "Rooms.send.notAllowed", defaultValue: "You cannot write in this group right now")
            return false
        }
        guard let api = try? appEnv.api() else { return false }
        typingTask?.cancel()
        typingTask = nil
        composingSent = false
        let mentions = room.map { outgoingMentions(in: body, room: $0) } ?? []
        pickedMentions = []
        // Taken before the field empties, which forgets the chip.
        let linkChip = linkPreviews.entry
        let linkPreview = linkPreviews.take(body)
        draftText = ""
        draftSync.onSent(acc: owner.rawValue, jid: chatJID)
        // The composer does not wait for the reply: it comes once the row is
        // stored, encrypted and written, which under OMEMO can take a while
        // (bundles fetched), and the row's <New> draws the bubble before it.
        // A refusal (before anything is stored, a mention out of the body)
        // is shown as the error.
        let sendAcc = owner.rawValue, sendChat = chatJID, replyID = replyTo.flatMap { TackyMessageKey($0)?.id }
        Task { [weak self] in
            do {
                if let at {
                    _ = try await api.messageSchedule(sendAcc, chat: sendChat, body: body, at: at, replyToID: replyID, mentions: mentions, silent: silent, linkPreview: linkPreview)
                } else {
                    try await api.messageSend(sendAcc, chat: sendChat, body: body, replyToID: replyID, mentions: mentions, silent: silent, linkPreview: linkPreview)
                }
            } catch where at != nil {
                // A scheduling refused at once: the reason, and the words back in the field.
                self?.scheduleRefused(error, body: body, linkChip: linkChip)
            } catch {
                self?.setError(error, operation: "message.send")
            }
        }
        return true
    }

    /// A text's correction, or a file's caption (`message set_caption`,
    /// libtacky 1.1.5), which may be emptied to remove it.
    func edit(_ message: TackyMessage, body: String) async -> Bool {
        let editedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEdit(message) else { return false }
        guard editedBody != message.body else { return true }
        guard let api = try? appEnv.api() else { return false }
        if message.isCaptioned {
            do {
                try await api.messageSetCaption(owner.rawValue, chat: chatJID, id: message.rowID, caption: editedBody)
            } catch {
                setError(error, operation: "message.set_caption")
                return false
            }
            return true
        }
        guard !editedBody.isEmpty else { return false }
        var waited: Duration = .zero
        while true {
            do {
                try await api.messageEdit(owner.rawValue, chat: chatJID, id: message.rowID, body: editedBody)
                return true
            } catch where Self.waitsForKeys(error) && waited < Self.keysWait {
                try? await Task.sleep(for: Self.keysRetry)
                waited += Self.keysRetry
            } catch {
                setError(error, operation: "message.edit")
                return false
            }
        }
    }

    /// how long a correction waits for the peer's keys before it is refused, and how often it tries
    static let keysWait: Duration = .seconds(10)
    static let keysRetry: Duration = .seconds(1)

    /// A correction into an encrypted chat is refused while the peer's keys are still being fetched
    /// (libtacky's TACKY_OMEMO_NOT_READY, "fetching keys for ..."): it goes once they are in. The wire
    /// carries the words alone.
    nonisolated static func waitsForKeys(_ error: any Error) -> Bool {
        guard case TackyError.backend(let words) = error else { return false }
        return words.localizedCaseInsensitiveContains("fetching keys")
    }

    /// The message's earlier forms, oldest first (`message revisions`).
    func revisions(of message: TackyMessage) async throws -> [TackyTypes.MessageRevision] {
        try await appEnv.api().messageRevisions(owner.rawValue, chat: chatJID, id: message.rowID)
    }

    /// Send with files in the tray: they and the words go as
    /// `ComposerTray.outgoing` pairs them -- an album or a file, the words
    /// its caption, the reply on it -- with what the tray already
    /// uploaded (`AttachmentService.stage`). The composer does not wait for
    /// the uploads still going: the message goes when they end, and their
    /// progress is the chat's `pendingUploads` from now.
    func sendTray(_ text: String, replyTo: TackyMessage? = nil) async -> Bool {
        guard !tray.isEmpty else { return await sendMessage(text, replyTo: replyTo) }
        // Refused as `sendMessage` refuses words, the tray kept for later.
        guard canSend else {
            lastError = isBlocked ? String(localized: "Chat.Error.blocked") : String(localized: .omemoSyncSetupFailed)
            return false
        }
        if let room, !room.canSend {
            lastError = String(localized: "Rooms.send.notAllowed", defaultValue: "You cannot write in this group right now")
            return false
        }
        let outgoing = ComposerTray.outgoing(words: text, items: tray.take())
        draftText = ""
        draftSync.onSent(acc: owner.rawValue, jid: chatJID)
        let replyID = replyTo.flatMap { TackyMessageKey($0)?.id }
        Task { [weak self] in
            await self?.sendAttachments(outgoing.files, albumCaption: outgoing.caption, replyTo: replyID)
        }
        return true
    }

    /// The files to the attachment service, which uploads them (or takes
    /// over what the tray uploaded) and sends them (the row arrives as
    /// `message New`): two or more as one album with
    /// `albumCaption` under them, as anotherim-js sends a tray of two or
    /// more; one with its own caption. To `chatJID`, as text goes: a room's
    /// bare JID would be a 1:1 chat with the room (BUG_86).
    func sendAttachments(_ picked: [PickedAttachment], albumCaption: String? = nil, replyTo: String? = nil) async {
        guard !picked.isEmpty else { return }
        guard let service = try? appEnv.attachmentService() else {
            lastError = XMPPError.notRunning.message
            return
        }
        if picked.count > 1, !picked.contains(where: \.isVoiceNote) {
            let caption = albumCaption ?? picked.lazy.compactMap(\.caption).first { !$0.isEmpty }
            do {
                try await service.sendAlbum(picked, caption: caption, replyTo: replyTo, account: owner, chat: chatJID)
            } catch is CancellationError {
            } catch {
                setError(error, operation: "attachment.send")
            }
            return
        }
        for (index, item) in picked.enumerated() {
            do {
                try await service.send(item, replyTo: index == 0 ? replyTo : nil, account: owner, chat: chatJID)
            } catch is CancellationError {
                return
            } catch {
                setError(error, operation: "attachment.send")
            }
        }
    }

    func retryUpload(_ upload: PendingUpload) async {
        guard let service = try? appEnv.attachmentService() else { return }
        do {
            try await service.retryUpload(id: upload.id, account: owner)
        } catch is CancellationError {
        } catch {
            setError(error, operation: "attachment.retry")
        }
    }

    func dismissUpload(_ upload: PendingUpload) async {
        await (try? appEnv.attachmentService())?.dismissUpload(id: upload.id, account: owner)
    }

    /// The uploads of this chat now, then every change the service reports.
    private func observeUploads() async {
        guard uploadsTask == nil, let service = try? appEnv.attachmentService() else { return }
        let owner = self.owner
        let chat = chatJID
        pendingUploads = await service.pendingUploads(account: owner, chat: chat)
        let events = await service.events()
        uploadsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                guard event.account == owner, let upload = event.upload, upload.chat == chat else { continue }
                self?.noteUpload(upload)
            }
        }
    }

    private func noteUpload(_ upload: PendingUpload) {
        if upload.finished {
            pendingUploads.removeAll { $0.id == upload.id }
        } else if let at = pendingUploads.firstIndex(where: { $0.id == upload.id }) {
            pendingUploads[at] = upload
        } else {
            pendingUploads.append(upload)
        }
    }

    func sendVoiceNote(fileURL: URL, durationMilliseconds: Int64) async {
        guard let service = try? appEnv.attachmentService() else {
            // No service to keep it as a failed upload: the recording goes.
            try? FileManager.default.removeItem(at: fileURL)
            lastError = XMPPError.notRunning.message
            return
        }
        do {
            try await service.sendVoiceNote(fileURL: fileURL, durationMilliseconds: durationMilliseconds, account: owner, chat: chatJID)
        } catch is CancellationError {
            return
        } catch {
            setError(error, operation: "voice.send")
        }
    }

    /// The account's sticker packs, which the composer's picker draws.
    var stickerLibrary: StickerLibrary {
        StickerLibrary.for(account: owner.rawValue, environment: appEnv)
    }

    /// A sticker from the picker (`stickers send`, anotherim-js
    /// sticker-picker.ts `#send`): to `chatJID` as words go; the row arrives
    /// by its `<New>`. The same gates as words: a blocked chat, a room that
    /// will not have us write. `replyTo` makes it a XEP-0461 reply, as
    /// words take one (the user, 2026-11-18: "replies with stickers do not
    /// work"); answers whether it went, so the composer drops its banner.
    @discardableResult
    func sendSticker(_ item: PackSticker, replyTo: TackyMessage? = nil) async -> Bool {
        guard canSend else {
            lastError = isBlocked ? String(localized: "Chat.Error.blocked") : String(localized: .omemoSyncSetupFailed)
            return false
        }
        if let room, !room.canSend {
            lastError = String(localized: "Rooms.send.notAllowed", defaultValue: "You cannot write in this group right now")
            return false
        }
        do {
            try await stickerLibrary.send(item, to: chatJID, replyToID: replyTo.flatMap { TackyMessageKey($0)?.id })
            return true
        } catch is CancellationError {
            return false
        } catch {
            setError(error, operation: "sticker.send")
            return false
        }
    }

    /// files dropped on the chat go into the tray, as a pick or a paste does
    func takeDropped(_ providers: [NSItemProvider], allowsFiles: Bool, limit: Int) async {
        let dropped = await ChatDrop.attachments(from: providers)
        tray.add(dropped.attachments, allowsFiles: allowsFiles, limit: limit)
        guard !dropped.unreadable.isEmpty else { return }
        let names = dropped.unreadable.filter { !$0.isEmpty }
        lastError = names.isEmpty
            ? String(localized: "Chat.drop.unreadableFile", defaultValue: "Could not read the dropped file")
            : String(localized: "Chat.drop.unreadable", defaultValue: "Could not read \(names.joined(separator: ", "))")
    }

    func reportAttachmentPickerError(_ error: any Error) {
        let cocoaError = error as? CocoaError
        guard cocoaError?.code != .userCancelled else { return }
        setError(error, operation: "attachment.picker")
    }

    // MARK: - Message actions

    /// Toggle one emoji on a row; the outcome is `message Reactions`. A
    /// refusal (not one emoji -- a peer's chip can be text -- or a secret
    /// chat) is said in a toast and the row stays as it was.
    func react(_ emoji: String, on message: TackyMessage) {
        guard canReact(message), !emoji.isEmpty, let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        let id = message.rowID
        Task { [weak self] in
            do {
                try await api.messageReact(acc, chat: chat, id: id, emoji: emoji)
            } catch {
                self?.reactionRefused(error)
            }
        }
    }

    private func reactionRefused(_ error: any Error) {
        let reason = XMPPError.from(error).message
        lastError = String(localized: "Chat.Error.reactionNotSent", defaultValue: "Reaction not sent: \(reason)")
        appEnv.logChatError(operation: "message.react", owner: owner, dialog: peer, error: error)
    }

    /// A tombstone; the view confirms first.
    func retract(_ message: TackyMessage) {
        guard canRetract(message), let api = try? appEnv.api() else { return }
        Task { await api.messageRetract(owner.rawValue, chat: chatJID, id: message.rowID) }
    }

    /// Gone from this device only (`message delete`): the others keep it,
    /// nothing is sent. The view confirms first; `message Deleted` takes the
    /// row out.
    func deleteForMe(_ message: TackyMessage) {
        deleteForMe([message])
    }

    /// Several picked rows go in one `message delete` with all their ids.
    func deleteForMe(_ messages: [TackyMessage]) {
        guard !messages.isEmpty, messages.allSatisfy(canDeleteForMe), let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        let ids = messages.map(\.rowID)
        Task { [weak self] in
            do {
                try await api.messageDelete(acc, chat: chat, ids: ids)
            } catch {
                self?.deleteRefused(error)
            }
        }
    }

    private func deleteRefused(_ error: any Error) {
        let reason = XMPPError.from(error).message
        lastError = String(localized: "Chat.Error.deleteFailed", defaultValue: "Message not deleted: \(reason)")
        appEnv.logChatError(operation: "message.delete", owner: owner, dialog: peer, error: error)
    }

    /// Send a failed row again (C6): a failed upload through `retry_upload`, the rest through `resend`.
    func retry(_ message: TackyMessage) {
        guard canRetry(message), let api = try? appEnv.api() else { return }
        if let first = message.attachments.first, first.url.isEmpty, !first.path.isEmpty {
            Task { await api.messageRetryUpload(owner.rawValue, chat: chatJID, id: message.rowID) }
        } else {
            Task { await api.messageResend(owner.rawValue, chat: chatJID, id: message.rowID, plaintext: false) }
        }
    }

    /// "Send without encryption": `resend … plaintext:1` for a row OMEMO could not wrap.
    func sendUnencrypted(_ message: TackyMessage) {
        guard allowsPlaintextFallback(message), let api = try? appEnv.api() else { return }
        Task { await api.messageResend(owner.rawValue, chat: chatJID, id: message.rowID, plaintext: true) }
    }

    /// Forward from the backend's own row; the copy arrives as a `New` in `to`.
    func forward(_ message: TackyMessage, to targets: [String]) {
        forward([message], to: targets)
    }

    /// Several messages go oldest first to each chat in turn, from one task
    /// so the order holds; a `comment` goes to each ahead of its forwards,
    /// as a message of its own (anotherim-js `forwardWithComment`).
    func forward(_ messages: [TackyMessage], to targets: [String], comment: String = "") {
        let ids = messages.filter { !$0.retracted }.sorted { $0.timestamp < $1.timestamp }.map(\.rowID)
        guard !ids.isEmpty, let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        let words = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { [weak self] in
            for target in targets {
                if !words.isEmpty {
                    do {
                        _ = try await api.messageSend(acc, chat: target, body: words)
                    } catch {
                        self?.setError(error, operation: "message.send")
                    }
                }
                for id in ids {
                    await api.messageForward(acc, chat: chat, id: id, to: target)
                }
            }
        }
    }

    /// The pending forward sent from the composer: its words first, when
    /// there are any, then the messages, oldest first.
    func sendPendingForward(comment: String, silent: Bool) async -> Bool {
        guard let pending = pendingForward, let api = try? appEnv.api() else { return false }
        if !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard await sendMessage(comment, silent: silent) else { return false }
        }
        pendingForward = nil
        let acc = owner.rawValue
        let target = chatJID
        for id in pending.ids {
            await api.messageForward(acc, chat: pending.sourceChat, id: id, to: target)
        }
        return true
    }

    /// The account's chats and contacts a message here can be forwarded to (`ForwardTargets`).
    func forwardTargets() async -> [ForwardTarget] {
        guard let api = try? appEnv.api() else { return [] }
        do {
            return ForwardTargets.rows(try await api.chatList(owner.rawValue), owner: owner, source: chatJID)
        } catch {
            setError(error, operation: "chatlist.get")
            return []
        }
    }

    /// Whether a forward target's chat sends encrypted, for the picker's
    /// mark (`ChatForwardPicker.isEncrypted`); nil when the backend does
    /// not say.
    func forwardTargetEncrypted(_ jid: String) async -> Bool? {
        guard let api = try? appEnv.api(), let chat = try? BareJID(chat: jid) else { return nil }
        return try? await api.omemoIsEnabled(owner.rawValue, jid: chat.rawValue)
    }

    /// Copy: this device only and for a while, as the selection's copy goes (`setPrivateString`),
    /// never to the other devices' universal clipboard.
    func copyBody(_ message: TackyMessage) {
        let body = message.body
        guard !body.isEmpty else { return }
        UIPasteboard.general.setPrivateString(body)
    }

    // MARK: - Permissions

    func canRetry(_ message: TackyMessage) -> Bool {
        message.isOutgoing && message.isFailed && !message.retracted && !isBlocked
    }

    func canReply(_ message: TackyMessage) -> Bool {
        canSend && !message.retracted && message.call == nil
    }

    func canReact(_ message: TackyMessage) -> Bool {
        canSend && !message.retracted && message.call == nil
    }

    /// Our own words, or the caption under our own file. A kind this app
    /// does not draw (a place, a poll) is no words to correct.
    func canEdit(_ message: TackyMessage) -> Bool {
        guard canSend, message.isOutgoing, !message.retracted, message.call == nil else { return false }
        if message.isCaptioned { return true }
        guard message.content?.type == .text, message.attachments.isEmpty else { return false }
        return !message.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// In a room a retraction names the room's stanza-id, which our own row
    /// has only once the room's echo came back; before that libtacky refuses it.
    func canRetract(_ message: TackyMessage) -> Bool {
        !isBlocked && message.isOutgoing && !message.retracted && message.call == nil
            && (!isGroupChat || !message.serverID.isEmpty)
    }

    /// Any row the backend gave an id, a call's and a tombstone's too.
    func canDeleteForMe(_ message: TackyMessage) -> Bool {
        !message.rowID.isEmpty
    }

    func canForward(_ message: TackyMessage) -> Bool {
        !message.retracted && message.call == nil && (!message.body.isEmpty || !message.attachments.isEmpty)
    }

    func allowsPlaintextFallback(_ message: TackyMessage) -> Bool {
        message.isOutgoing && message.isFailed && message.encryption == "omemo" && message.failReason == "encrypt" && !isBlocked
            && !isEncryptionFixed
    }

    /// A room moderator may retract someone else's message (XEP-0425).
    func canModerate(_ message: TackyMessage) -> Bool {
        guard let room, !message.isOutgoing, !message.retracted, message.call == nil else { return false }
        return room.abilities.canModerateMessages
    }

    /// The row a reply quotes when the window holds it, for the quote's
    /// thumbnail; a lookup by stamp, nil for a row that is no reply.
    func replyTarget(for message: TackyMessage) -> TackyMessage? {
        guard message.replyToTimestamp > 0, let index = ChatScreenLayout.index(of: message.replyToTimestamp, in: messages) else { return nil }
        return messages[index]
    }

    /// The name the reply quote gives the quoted author.
    func replyAuthorName(for message: TackyMessage) -> String {
        let author = message.replyAuthorJID
        if isGroupChat {
            if author.isEmpty { return String(localized: .chatMessageYou) }
            if let room, let nick = RoomAddress.nick(ofOccupant: author) {
                return nick == room.state.me.nick ? String(localized: .chatMessageYou) : nick
            }
            let bare = author.lowercased()
            return bare == owner.rawValue ? String(localized: .chatMessageYou) : (room?.displayName(ofJID: bare) ?? bare)
        }
        if author.isEmpty {
            return message.replyTo.lowercased() == owner.rawValue ? String(localized: .chatMessageYou) : title
        }
        let bare = String(author.split(separator: "/", maxSplits: 1).first ?? Substring(author)).lowercased()
        return bare == owner.rawValue ? String(localized: .chatMessageYou) : title
    }

    /// Who gave a reaction, as the reply quote names an author: "You", an
    /// occupant's nick (or the room's name for a real JID), else the chat's
    /// title for the peer of a 1:1. libtacky lists reactors as it stored
    /// them: bare JIDs in a 1:1, `room/nick` or real JIDs in a room.
    func reactorName(_ reactor: String) -> String {
        let you = String(localized: .chatMessageYou)
        if let room, let nick = RoomAddress.nick(ofOccupant: reactor) {
            return nick == room.state.me.nick ? you : nick
        }
        let bare = String(reactor.split(separator: "/", maxSplits: 1).first ?? Substring(reactor)).lowercased()
        if bare == owner.rawValue { return you }
        if let room { return room.displayName(ofJID: bare) }
        return bare == peer.rawValue ? title : reactor
    }

    // MARK: - Group chats (GROUPCHATS-SPEC.md §3)

    /// "Delete for everyone" as a moderator; the tombstone comes back as `message Retracted`.
    func moderate(_ message: TackyMessage, reason: String?) {
        guard canModerate(message), let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        let id = message.rowID
        Task { [weak self] in
            do {
                try await api.messageModerate(acc, chat: chat, id: id, reason: reason)
            } catch {
                self?.setError(error, operation: "message.moderate")
            }
        }
    }

    /// Put `@nick ` into the composer (a long press on an author).
    func mention(_ nick: String) {
        guard isGroupChat, !nick.isEmpty else { return }
        let separator = draftText.isEmpty || draftText.hasSuffix(" ") ? "" : " "
        pickedMentions.insert(nick)
        setDraftText(draftText + separator + "@" + nick + " ")
    }

    /// A pick from the `@` list: the query in the composer becomes `@nick `.
    func pickMention(_ nick: String, for query: RoomMentions.Query) {
        pickedMentions.insert(nick)
        setDraftText(RoomMentions.complete(draftText, query: query, nick: nick))
    }

    /// What goes out with `body`: an `@nick` typed by hand names whoever is in the room under it now;
    /// a member who is out and the whole room only when picked.
    private func outgoingMentions(in body: String, room: RoomViewModel) -> [TackyTypes.Mention] {
        let me = room.state.me.nick
        let candidates = room.mentionCandidates.filter { $0.nick != me }
        let picked = candidates.filter { !$0.isPresent && pickedMentions.contains($0.nick) }
        return RoomMentions.mentions(
            in: body,
            room: room.roomJID,
            nicks: candidates.filter(\.isPresent).map(\.nick) + picked.map(\.nick),
            everyone: pickedMentions.contains(RoomMentions.everyoneToken),
            absent: Dictionary(picked.map { ($0.nick, $0.jid) }) { first, _ in first }
        )
    }

    /// Accept a stored room invite (in this chat or the room's own `?join` chat).
    func acceptInvite(_ message: TackyMessage) {
        guard let invite = message.invite, let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        Task { [weak self] in
            do {
                try await api.mucAcceptInvite(acc, chat: chat, id: message.rowID)
                await RoomService(api: api, account: acc, room: invite.room).followAfterJoin(preferredNick: nil)
            } catch {
                self?.setError(error, operation: "muc.acceptInvite")
            }
        }
    }

    func declineInvite(_ message: TackyMessage) {
        guard message.invite != nil, let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        Task { [weak self] in
            do {
                try await api.mucDeclineInvite(acc, chat: chat, id: message.rowID)
            } catch {
                self?.setError(error, operation: "muc.declineInvite")
            }
        }
    }

    /// "Clear history…" (ClearHistory.swift): any chat but a secret one, whose history has its own verbs
    var canClearHistory: Bool {
        !isSecretChat
    }

    /// whether the cleared rows stay in this device's archive (`preserve_history`), for the question's words
    var keepsClearedHistory: Bool {
        appEnv.privacySettings.isOn(.preserveHistory)
    }

    func clearHistory() async {
        guard let api = try? appEnv.api() else { return }
        do {
            try await api.messageClearHistory(owner.rawValue, chat: chatJID)
        } catch {
            setError(error, operation: "message.clearHistory")
        }
    }

    private func makeAudio() -> ChatAudioPlayer {
        let audio = ChatAudioPlayer()
        let owner = owner
        let chat = peer
        audio.upcoming = { [weak self] url in
            self.flatMap { ChatAudioPlayer.next(after: url, in: $0.messages) }
        }
        audio.stateOf = { [weak appEnv] attachment in
            guard let service = try? appEnv?.attachmentService() else { return .notLoaded }
            return await service.state(of: attachment, account: owner)
        }
        audio.states = { [weak self] url in self?.attachmentStates.states(of: url) }
        audio.fetch = { [weak self] attachment in
            guard let self, !isBlocked, let service = try? appEnv.attachmentService(),
                  let message = messages.last(where: { $0.attachments.contains { $0.url == attachment.url } }) else { return }
            await service.autoFetch(attachment, of: message, account: owner, chat: chat, isContact: Self.autoFetchesAsContact(entry))
        }
        return audio
    }

    /// What a message's menu offers of pins: for this account, and for both or everyone where we may.
    func pinMenu(_ message: TackyMessage) -> ChatPinMenu {
        ChatPinMenu(
            canPin: ChatPinsModel.canPin(message),
            mine: pins.isPinnedForMe(message),
            shared: pins.isPinnedShared(message),
            canShare: canPinShared,
            forEveryone: pins.sharedIsForEveryone
        )
    }

    /// What a link tapped in a bubble's words opens (`BodyLinks`): a mention the person, an `xmpp:`
    /// address the app's own links, anything else the system.
    enum LinkTarget: Equatable {
        /// a room's occupant or member, by nick
        case member(String)
        /// a member out of the room, by address
        case memberAddress(String)
        case contact(BareJID)
        /// an `xmpp:` link for the app's own links (`AppEnvironment.links`)
        case xmpp(String)
        case system
        /// a mention of the whole room, a role or ourselves: nothing to open
        case nothing
    }

    func linkTarget(_ url: URL) -> LinkTarget {
        if let uri = BodyLinks.mentionURI(of: url) {
            if let room, let nick = RoomMentions.nick(fromURI: uri, room: room.roomJID) { return .member(nick) }
            let address = uri.dropFirst("xmpp:".count).prefix { $0 != "?" }
            guard uri.lowercased().hasPrefix("xmpp:"), let jid = try? BareJID(String(address)), jid != owner else { return .nothing }
            if let room, room.mentionCandidates.contains(where: { $0.jid == jid.rawValue }) { return .memberAddress(jid.rawValue) }
            return .contact(jid)
        }
        return url.scheme?.lowercased() == "xmpp" ? .xmpp(url.absoluteString) : .system
    }

    /// A room member's `@nick` the sender's app sent as words only, to be marked as a mention
    /// (`ChatMessageContainerItem.Config.nickMentions`); none outside a room.
    func nickMentions(in body: String) -> [TackyTypes.Mention] {
        guard let room, body.contains("@") else { return [] }
        return RoomMentions.mentions(in: body, room: room.roomJID, nicks: room.mentionNicks)
    }

    // MARK: - Mentions of us

    /// How far past the read point the mentions are looked for: pages of rows, so many of them.
    static let mentionPage = 200
    static let mentionPages = 5

    /// The rows naming us past the read point, oldest first: the @ button's count and its jumps.
    var unreadMentions: [Int64] {
        mentions.unread
    }

    /// The rows naming us past the read point, read from the store a page at a time: the chat list
    /// counts them (`unread_mentions`) but does not say where they are.
    private func seekMentions() {
        let wanted = entry?.unreadMentions
        guard isGroupChat, wanted != 0, let api = try? appEnv.api() else { return }
        let visit = visit
        let acc = owner.rawValue
        let chat = chatJID
        let tag = "\(chatJID)/mentions"
        Task { [weak self] in
            guard let point = try? await api.messageReadPoint(acc, chat: chat), point.unread > 0 else { return }
            var found: [(Int64, String)] = []
            var after = point.timestamp
            for _ in 0 ..< ChatViewModel.mentionPages {
                guard let page = try? await api.messageHistory(acc, chat: chat, limit: ChatViewModel.mentionPage, tag: tag, after: after) else { break }
                found += page.filter { $0.mentionsMe && !$0.isOutgoing && !$0.retracted }.map { ($0.timestamp, $0.rowID) }
                if let wanted, found.count >= wanted { break }
                guard page.count >= ChatViewModel.mentionPage, let last = page.map(\.timestamp).max() else { break }
                after = last
            }
            guard let self, self.visit == visit else { return }
            addMentions(found)
        }
    }

    private func addMentions(_ rows: [(Int64, String)]) {
        guard mentions.add(rows, after: markedRead) else { return }
        dropShownMentions()
    }

    /// The rows the list shows now: a mention among them is seen. Reading is not moved by it.
    func rowsShown(_ ids: [ChatScreenItem.ID]) {
        shownRows = Set(ids)
        dropShownMentions()
    }

    /// A mention the list shows is seen; not while the list is still landing.
    private func dropShownMentions() {
        guard !holdsReading else { return }
        mentions.dropShown(shownRows)
    }

    /// To the oldest mention not seen yet.
    func gotoNextMention() {
        guard let next = mentions.next() else { return }
        goto(timestamp: next)
    }

    /// Every mention read: the read point goes to the newest of them. A chat has one read point, so
    /// what came before it is read with them and what came after stays unread (anotherim-js
    /// `markMentionsRead`).
    func markMentionsRead() {
        guard let api = try? appEnv.api(), let (newest, rowID) = mentions.readAll() else { return }
        guard newest > markedRead else { return }
        markedRead = newest
        let acc = owner.rawValue
        let chat = chatJID
        Task {
            await api.messageMarkOwnRead(acc, chat: chat, id: rowID)
            await api.messageMarkDisplayed(acc, chat: chat, id: rowID)
        }
    }

    /// The stanza libtacky stored for the message (`message raw_xml`), laid out by `MessageXML.formatted`.
    func rawXML(of message: TackyMessage) async throws -> String {
        try await appEnv.api().messageRawXML(owner.rawValue, chat: chatJID, id: message.rowID)
    }

    /// A call invite's join refused as a call that could not be encrypted, waiting for the user's yes
    /// (`joinCallWithoutEncryption`); nil to dismiss it.
    @Published var clearJoinAsk: ClearJoinAsk?

    struct ClearJoinAsk: Equatable {
        let message: TackyMessage
        let video: Bool
    }

    /// The yes to "Call without encryption?" for the refused join.
    @discardableResult
    func joinCallWithoutEncryption() -> Bool {
        guard let ask = clearJoinAsk else { return false }
        clearJoinAsk = nil
        return joinCall(from: ask.message, video: ask.video, allowClear: true)
    }

    /// Join the call a stored `call_invite` points at (it settles the row too).
    /// Whether the join went out (the call screen opens then). `allowClear` only after the user's
    /// yes; a refusal for want of encryption is `clearJoinAsk`.
    @discardableResult
    func joinCall(from message: TackyMessage, video: Bool, allowClear: Bool = false) -> Bool {
        guard let invite = message.callInvite, invite.isJoinable, let api = try? appEnv.api() else { return false }
        // The session opens on the call's `Joined` (CallsModel); a live 1:1 call holds the line.
        if appEnv.calls?.hasLiveOneToOneCall == true {
            lastError = String(localized: "Rooms.call.busy", defaultValue: "Finish the current call first")
            return false
        }
        let acc = owner.rawValue
        let chat = chatJID
        Task { [weak self] in
            do {
                try await api.groupcallJoin(acc, chat: chat, id: message.rowID, video: video, allowClear: allowClear)
            } catch {
                if !allowClear, GroupCallClear.isRefusal(error) {
                    self?.clearJoinAsk = ClearJoinAsk(message: message, video: video)
                } else {
                    self?.setError(error, operation: "groupcall.join")
                }
            }
        }
        return true
    }

    func declineCall(_ message: TackyMessage) {
        guard message.callInvite != nil, let api = try? appEnv.api() else { return }
        let acc = owner.rawValue
        let chat = chatJID
        Task { [weak self] in
            do {
                try await api.groupcallDecline(acc, chat: chat, id: message.rowID)
            } catch {
                self?.setError(error, operation: "groupcall.decline")
            }
        }
    }

    // MARK: - OMEMO (F2)

    func toggleEncryption() {
        if let room, let enabled = encryptionSwitch {
            guard !isEncryptionFixed else { return }
            Task { await room.setEncryption(!enabled) }
            return
        }
        guard supportsOMEMO, let current = omemoEnabled, let api = try? appEnv.api() else { return }
        Task { await api.omemoSetEnabled(owner.rawValue, jid: chatJID, enabled: !current) }
    }

    private func refreshOMEMO() async {
        guard supportsOMEMO, let api = try? appEnv.api() else { return }
        do {
            let enabled = try await api.omemoIsEnabled(owner.rawValue, jid: chatJID)
            applyOMEMO(enabled: enabled)
            omemoDevices = try await api.omemoTrustList(owner.rawValue, jid: chatJID)
        } catch {
            appEnv.logChatError(operation: "omemo.isEnabled", owner: owner, dialog: peer, error: error)
        }
    }

    private func applyOMEMO(enabled: Bool) {
        omemoEnabled = enabled
        // Keys are fetched ahead of the first send, once per chat and session.
        if enabled, !omemoPrepared, let api = try? appEnv.api() {
            omemoPrepared = true
            Task { await api.omemoPrepareChat(owner.rawValue, jid: chatJID) }
        }
    }

    // MARK: - Blocking, mute, calls (header)

    /// The chat's standing on the account's block list, as the app keeps
    /// it (`AppEnvironment.blockedJIDs`, from `blocking Changed`); read
    /// whole only while nothing was heard yet, and kept for the next chat.
    private func refreshBlocking() async {
        guard !isSelfChat, !isGroupChat, let api = try? appEnv.api() else {
            applyBlocked(false)
            return
        }
        if let blocked = appEnv.blockedJIDs[owner] {
            applyBlocked(blocked.contains(chatJID))
        } else if let list = try? await api.blockingList(owner.rawValue) {
            appEnv.noteBlocked(account: owner, list: list)
            applyBlocked(appEnv.blockedJIDs[owner]?.contains(chatJID) ?? false)
        }
    }

    private func applyBlocked(_ blocked: Bool) {
        isBlocked = blocked
        updateCanSend()
    }

    /// A pin for both (a 1:1 chat with a mutual subscription) or for everyone (a room's moderator, admin or
    /// owner), offered only where libtacky would send it: never in a room's private chat, a secret chat, a chat
    /// through a gateway, whose network gets no pin, or the self chat (anotherim-js state/shared-pins.ts `canPin`)
    var canPinShared: Bool {
        if let room { return room.abilities.canPinForEveryone }
        guard !isSelfChat, !isSecretChat, !chatJID.contains("/"),
              GatewayDomains.shared.knownNetwork(of: peer.rawValue, acc: owner.rawValue) == nil
        else { return false }
        return subscriptionStanding?.subscription == "both"
    }

    func block() async {
        guard !isSelfChat, let api = try? appEnv.api() else { return }
        do {
            try await api.block(owner.rawValue, jids: [chatJID])
        } catch {
            setError(error, operation: "blocking.block")
        }
    }

    func unblock() async {
        guard let api = try? appEnv.api() else { return }
        do {
            try await api.unblock(owner.rawValue, jids: [chatJID])
        } catch {
            setError(error, operation: "blocking.unblock")
        }
    }

    /// The chat's level for its Notifications menu; a chat with no row yet as the mute mirror has it.
    var notifyLevel: ChatNotifyLevel {
        if let entry { return ChatNotifyLevel(entry: entry) }
        return appEnv.isMuted(account: owner, jid: chatJID) ? .off : .all
    }

    /// A level from the Notifications menu: all messages, a room's mentions only, quiet, off for a time.
    func setNotify(_ choice: ChatNotifyChoice) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.apply(choice, api: api, owner: owner, jid: entry?.jid ?? chatJID)
    }

    func mute(_ choice: MuteChoice) async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.mute(api: api, owner: owner, jid: entry?.jid ?? chatJID, choice: choice)
    }

    func unmute() async {
        guard let api = try? appEnv.api() else { return }
        await MuteActions.unmute(api: api, owner: owner, jid: entry?.jid ?? chatJID)
    }

    func setPinned(_ pinned: Bool) async {
        guard let api = try? appEnv.api() else { return }
        if pinned {
            await api.chatPin(owner.rawValue, jid: entry?.jid ?? chatJID)
        } else {
            await api.chatUnpin(owner.rawValue, jid: entry?.jid ?? chatJID)
        }
        if isGroupChat {
            await RoomPinMirror.shared.pin(api, acc: owner.rawValue, chat: chatJID, pinned: pinned)
        }
    }

    /// Ring the peer through the calls model (the calls person's `startCall`).
    func startCall(video: Bool) {
        guard canCall, let calls = appEnv.calls else { return }
        let peer = peer
        let owner = owner
        Task { @MainActor in
            await calls.startCall(to: peer, account: owner, video: video)
        }
    }

    private func updateCanSend() {
        canSend = !isBlocked
        let callable = !isGroupChat && !isBlocked && !isSelfChat && (entry?.callable ?? false)
        canCall = callable && isOnline
        callBack.update(shown: callable, ready: canCall)
    }

    /// The chat row, when the screen was opened without it: the chat
    /// list's copy (`AppEnvironment.heldChatRow`), else read once.
    private func refreshEntryIfNeeded() async {
        if entry == nil, let row = appEnv.heldChatRow?(owner, chatJID) ?? appEnv.heldChatRow?(owner, peer.rawValue) {
            takeRow(row)
        }
        if entry == nil {
            await rereadEntry()
        } else {
            updateCanSend()
        }
        await readGateway()
    }

    /// whether the contact is behind a gateway, for the presence gate, with a chat row or without
    private func readGateway() async {
        guard !isGroupChat, !isSelfChat, let api = try? appEnv.api(),
              let kind = await GatewayDomains.shared.kind(of: chatJID, acc: owner.rawValue, api: api)
        else { return }
        isBehindGateway = kind.behind
    }

    /// The chat row read again; with none (a stranger written to from a
    /// contact page or a search), the roster's standing for the presence
    /// gate, so the first message is not sent only to bounce.
    private func rereadEntry() async {
        guard let api = try? appEnv.api() else {
            updateCanSend()
            return
        }
        if let rows = try? await api.chatList(owner.rawValue),
           let row = rows.first(where: { RoomAddress.sameChat($0.jid, chatJID) })
        {
            takeRow(row)
        } else if !isGroupChat, !isSelfChat, let roster = try? await api.rosterGet(owner.rawValue) {
            let item = roster.first { $0.jid.lowercased() == chatJID }
            rosterStanding = .init(subscription: item?.subscription ?? "none", ask: item?.ask ?? "")
        }
        updateCanSend()
    }

    /// A row found for a chat opened without one: as a `chatlist Item`
    /// gives it, its presence and the name it carries with it.
    private func takeRow(_ row: ChatEntry) {
        applyEntry(row)
        if !isGroupChat { peerPresence.apply(row) }
        if !isGroupChat, !isSelfChat, let name = normalized(row.name) { peerDisplayName = name }
    }

    /// Opened again -- from the contacts, a search hit, a member list -- a
    /// closed chat is a conversation again (web's `Store.openChat`).
    private func reopenIfClosed() async {
        guard let entry, entry.closed, let api = try? appEnv.api() else { return }
        await api.chatReopen(owner.rawValue, jid: entry.jid)
    }

    private func applyEntry(_ row: ChatEntry) {
        entry = row
        updateCanSend()
    }

    // MARK: - The draft

    /// Whether we may set the chat's timer: a contact's, or a room's we moderate
    /// (libtacky takes a room's only from the room or a moderator). Not a
    /// PM's or a secret chat's: a PM shows its timer only.
    var canSetDisappearing: Bool {
        guard disappearing.isSupported, !isSecretChat else { return false }
        if let room {
            let me = room.state.me
            return me.role.lowercased() == "moderator" || me.isAdminOrOwner
        }
        return !isGroupChat && !chatJID.contains("/")
    }

    private var isSecretChat: Bool {
        SecretChat.isSecret(jid: chatJID, kind: entry?.kind)
    }

    /// The chat's draft as the store tells it from here on: another device's words, or what a read
    /// of the store found. A secret chat's is this device's own, read once.
    private func observeDraft() {
        guard draftListener == nil else { return }
        let key = ChatDrafts.key(chatJID)
        draftListener = appEnv.sync.listen(prefix: key) { [weak self] change in
            guard let self, change.account == owner, change.key == key, change.remote else { return }
            heardDraft(change.value)
        }
        if isSecretChat {
            Task { [weak self] in await self?.readSecretDraft() }
        } else if appEnv.sync.isLoaded(owner) {
            heardDraft(appEnv.sync.value(owner, key))
        }
    }

    private func heardDraft(_ stored: SyncValue?) {
        guard !isSecretChat else {
            if stored != nil {
                Task { [appEnv, owner, chatJID] in await ChatDrafts.dropStored(owner: owner, jid: chatJID, sync: appEnv.sync) }
            }
            return
        }
        let stamp = stored.map { String($0.stamp) } ?? ""
        if let applied = draftSync.incoming(acc: owner.rawValue, jid: chatJID, text: ChatDrafts.words(stored), stamp: stamp) {
            draftText = applied
        }
    }

    private func readSecretDraft() async {
        guard let api = try? appEnv.api() else { return }
        let words = await ChatDrafts.secretWords(api: api, owner: owner, jid: chatJID)
        guard !words.isEmpty else { return }
        if let applied = draftSync.incoming(acc: owner.rawValue, jid: chatJID, text: words, stamp: "") {
            draftText = applied
        }
    }

    // MARK: - Names

    /// The row's name (it carries the roster name and the nick a person
    /// publishes or carried: `nick get` is a subset of it, and a changed
    /// nick re-sends the row); for a stranger the row names nothing, their
    /// card once per screen while online.
    private func refreshPeerDisplayName() async {
        guard !isSelfChat, !isGroupChat, let api = try? appEnv.api() else { return }
        if let name = normalized(entry?.name) {
            peerDisplayName = name
            return
        }
        if isOnline, !vcardFetchRequested {
            vcardFetchRequested = true
            if let card = try? await api.vcardFetch(owner.rawValue, jid: chatJID),
               let value = normalized(card.fullName) ?? normalized(card.nickname)
            {
                peerDisplayName = value
                return
            }
        }
        peerDisplayName = initialDisplayName ?? peerDisplayName
    }

    private func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Events

    private func isThisChat(_ jid: String) -> Bool {
        RoomAddress.sameChat(jid, chatJID)
    }

    /// The events `handle` acts on, picked on the runtime before they are
    /// queued for the main actor: this account's, and of those only what
    /// names this chat or every chat. A catch-up of other chats no longer
    /// wakes the open one for each of its rows.
    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, chatJID: String) -> Bool {
        if case .backendDead = event.kind { return true }
        guard event.account == owner else { return false }
        let ours = { (jid: String) in RoomAddress.sameChat(jid, chatJID) }
        switch event.kind {
        case .connectionState, .blockingChanged:
            return true

        case .rosterChanged(let action, let jid):
            // A roster read whole; a push re-sends the chat's row itself.
            return action == "clear" || jid.isEmpty

        case .messageCatchupStarted(let jid), .messageCatchupDone(let jid, _), .messageCleared(let jid):
            return jid.isEmpty || ours(jid)

        case .messageNew(let jid, _), .messageEdited(let jid, _), .messageRemoved(let jid, _), .messageTail(let jid, _), .messageDeleted(let jid, _):
            return ours(jid)

        case .messageStatus(let jid, _, _, _, _, _, _), .messageReactions(let jid, _, _), .messageConfirmed(let jid, _, _, _), .messageRetracted(let jid, _, _, _):
            return ours(jid)

        case .messageChatState(let jid, _, _), .messageOwnRead(let jid, _), .chatListRemove(let jid):
            return ours(jid)

        case .omemoEnabled(let jid, _), .omemoTrustList(let jid, _), .omemoTrustChanged(let jid, _), .omemoFingerprintChanged(let jid, _, _):
            return ours(jid)

        case .chatListItem(let row):
            return ours(row.jid)

        case .presenceChanged, .presenceOwn, .statusChanged:
            // A room draws no peer line: its model is not woken for them.
            return !chatJID.hasSuffix(RoomAddress.joinSuffix) && ChatPeerPresence.wants(event, chatJID: chatJID)

        default:
            return false
        }
    }

    private func connectionChanged(_ state: XMPPConnectionState) async {
        let wasOnline = isOnline
        isOnline = state.permitsOnlineActions
        updateCanSend()
        peerPresence.setConnected(isOnline)
        if case .ready = state {
            // A reconnect retries the failed directions, never reloads.
            // The block list comes as `blocking Changed` of itself, the
            // OMEMO switch and devices as `omemo <Enabled>` and
            // `<TrustList>`; only a stranger's card waits for a session.
            retry()
            if !wasOnline { await refreshPeerDisplayName() }
        } else if !isOnline {
            // A catch-up cut off by the drop never closes: what it held goes now.
            endCatchup()
            releaseHeldReading()
        }
    }

    /// The peer's chat state, to the header's line; a typing state lapses on its own.
    private func showPeerChatState(_ state: String) {
        peerTypingTask?.cancel()
        peerTypingTask = nil
        peerPresence.chatState(state)
        if state == "composing" { expirePeerTyping() }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func handle(_ event: XMPPEvent) async {
        if case .backendDead = event.kind {
            endCatchup()
            releaseHeldReading()
            return
        }
        guard event.account == owner else { return }

        switch event.kind {
        case .connectionState(let state):
            await connectionChanged(state)

        case .messageCatchupStarted(let jid):
            if jid.isEmpty || isThisChat(jid) { catchupStarted() }

        case .messageCatchupDone(let jid, let count):
            if jid.isEmpty || isThisChat(jid) { catchupDone(count: count, ownRun: !jid.isEmpty) }

        case .messageNew(let jid, let message):
            guard isThisChat(jid) else { return }
            if !isGroupChat, !message.isOutgoing { peerPresence.typingLapsed() }
            if message.isOutgoing { dropNewMessages() }
            if message.mentionsMe, !message.isOutgoing, !message.retracted { addMentions([(message.timestamp, message.rowID)]) }
            // Off the tail the row waits in the store for the forward
            // paging: inserting it would leave a gap for ever. An open
            // catch-up bracket is no reason to drop: the row is shown at
            // once -- our own send most of all, which used to vanish for the
            // length of the sync -- and `reconcile` fills in beneath it,
            // since a row that lands during a bracket does not move
            // `synced`.
            guard atTail, runFits(message) else { return }
            apply([message], vouched: !catchupBusy)
            markReadIfReading()

        case .messageEdited(let jid, let message):
            guard isThisChat(jid), runFits(message) else { return }
            apply([message], vouched: !catchupBusy)

        case .messageRemoved(let jid, let timestamp):
            guard isThisChat(jid) else { return }
            removeRow(timestamp)

        case .messageDeleted(let jid, let ids):
            guard isThisChat(jid) else { return }
            removeRows(ids: Set(ids))

        case .messageStatus(let jid, let timestamp, let serverStatus, let remoteStatus, let failReason, let encryption, let error):
            guard isThisChat(jid), !holdsTick(timestamp, remoteStatus, alone: [serverStatus, failReason, encryption, error].allSatisfy { $0 == nil })
            else { return }
            // Every key the event carries wins, including an empty one.
            patchRow(timestamp) { fields in
                if let serverStatus { fields["server_status"] = .string(serverStatus) }
                if let remoteStatus { fields["remote_status"] = .string(remoteStatus) }
                if let failReason { fields["fail_reason"] = .string(failReason) }
                if let encryption { fields["encryption"] = .string(encryption) }
                if let error { fields["error"] = .string(error) }
            }

        case .messageReactions(let jid, let timestamp, let reactions):
            guard isThisChat(jid) else { return }
            patchRow(timestamp) { fields in
                fields["reactions"] = .object(reactions.mapValues { reaction in
                    .object(["reactors": JSONValue(reaction.reactors), "mine": .bool(reaction.mine)])
                })
            }

        case .messageConfirmed(let jid, let timestamp, let newTimestamp, let serverStatus):
            guard isThisChat(jid) else { return }
            confirmed(timestamp, moved: newTimestamp, serverStatus: serverStatus)

        case .messageRetracted(let jid, let timestamp, let moderatedBy, let reason):
            guard isThisChat(jid) else { return }
            // A tombstone: kept for paging and anchoring, its payload gone;
            // a moderator's says who and why (§3.5). Same row, same id (§0).
            patchRow(timestamp) { fields in
                fields["retracted"] = .bool(true)
                // What it said is kept (`preserve_history`, on by default): "Edit history" shows it.
                fields["has_history"] = .bool(true)
                fields["content"] = nil
                if !moderatedBy.isEmpty { fields["moderated_by"] = .string(moderatedBy) }
                if !reason.isEmpty { fields["moderation_reason"] = .string(reason) }
            }

        case .messageTail(let jid, let timestamp):
            guard isThisChat(jid) else { return }
            tailTimestamp = timestamp
            if !atTail, !messages.isEmpty, newestTimestamp == timestamp {
                atTail = true
                markReadIfReading()
            } else if !atTail, isAtBottom, timestamp > newestTimestamp {
                // a reader at the end of a window off the tail gets what came
                loadNewer()
            }

        case .messageChatState(let jid, let state, _):
            // A room's typing is the room model's (the header names who).
            guard isThisChat(jid), !isBlocked, !isGroupChat else { return }
            showPeerChatState(state)

        case .messageCleared(let jid):
            guard jid.isEmpty || isThisChat(jid) else { return }
            refreshWindow()
            selection.clear()

        case .messageOwnRead(let jid, let timestamp):
            guard isThisChat(jid) else { return }
            markedRead = max(markedRead, timestamp)

        case .chatListItem(let row):
            guard isThisChat(row.jid) else { return }
            applyEntry(row)
            peerPresence.apply(row)
            if let name = normalized(row.name) {
                peerDisplayName = name
            }

        case .chatListRemove(let jid):
            guard isThisChat(jid) else { return }
            entry = nil
            updateCanSend()

        case .blockingChanged(let list):
            appEnv.noteBlocked(account: owner, list: list)
            guard !isSelfChat, !isGroupChat else { return }
            applyBlocked(list.contains { $0.lowercased() == chatJID })

        case .omemoEnabled(let jid, let enabled):
            guard isThisChat(jid), supportsOMEMO else { return }
            applyOMEMO(enabled: enabled)

        case .omemoTrustList(let jid, let rows):
            guard isThisChat(jid), supportsOMEMO else { return }
            omemoDevices = rows

        case .omemoTrustChanged(let jid, _), .omemoFingerprintChanged(let jid, _, _):
            guard isThisChat(jid), supportsOMEMO else { return }
            await refreshOMEMO()

        case .rosterChanged(let action, let jid) where action == "clear" || jid.isEmpty:
            // A roster push re-sends the chat's row (chatlist <Item>), and a
            // changed nick does too, its name with it; a roster read whole
            // (`clear`) only says the list changed: read it.
            await rereadEntry()

        case .presenceChanged, .presenceOwn, .statusChanged:
            peerPresence.handle(event)

        default:
            break
        }
    }

    // MARK: - Errors

    private func scheduleRefused(_ error: any Error, body: String, linkChip: ComposerLinkPreviews.Entry?) {
        if draftText.isEmpty {
            setDraftText(body)
            linkPreviews.restore(linkChip)
        }
        lastError = ScheduleRules.refusalText(error) + ". "
            + String(localized: "Chat.schedule.backInField", defaultValue: "The message is back in the field")
        appEnv.logChatError(operation: "message.schedule", owner: owner, dialog: peer, error: error)
    }

    private func setError(_ error: any Error, operation: String) {
        lastError = XMPPError.from(error).message
        appEnv.logChatError(operation: operation, owner: owner, dialog: peer, error: error)
    }
}

// MARK: - Row patching

private extension TackyMessage {
    /// The row with some wire fields rewritten: `raw` is the whole frame, so
    /// re-reading it keeps everything the event did not name.
    func patched(_ mutate: (inout [String: JSONValue]) -> Void) -> TackyMessage {
        var fields = raw.objectValue
        mutate(&fields)
        return TackyMessage(.object(fields))
    }
}
