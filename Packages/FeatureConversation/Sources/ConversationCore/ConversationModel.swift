import AnotherModels
import Foundation
import Observation

/// The composer: the words, what they answer or edit, the files going with them.
public struct Composer: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case new
        case reply(MessageItem)
        case edit(MessageItem)
    }

    public var text = ""
    public var mode = Mode.new
    public var files: [OutgoingFile] = []
    /// The link whose preview the user turned down (the chip's cross).
    public var declinedPreview: URL?

    public init() {}

    public var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty
    }
}

/// The open chat: the window of history and its rows, the header, the
/// composer with its draft and typing state, read marks by what was seen,
/// who types, and the actions on a message.
@MainActor
@Observable
public final class ConversationModel {
    public let chat: ChatID
    public let window: TranscriptWindow
    public private(set) var header: ChatHeader
    public var composer = Composer()
    /// Who types now: nicks in a room, `[""]` for the peer of a 1:1.
    public private(set) var typing: [String] = []
    /// Messages chosen in selection mode, by key.
    public var selection: Set<Int64>?
    /// Something to say in an alert.
    public var error: String?
    /// Rows that arrived below while the reader was reading above.
    public private(set) var unseenBelow = 0
    /// What the room just said that the person should see (a decline, a call
    /// that did not start): an alert, until dismissed. A new topic shows in the header.
    public var notice: RoomNotice?
    /// The reader is at the newest row; new ones keep it there.
    /// The transcript is not at its newest row (it sets this as it
    /// scrolls): the jump button over the composer shows.
    public var awayFromNewest = false
    /// Goes up when the jump button asks the transcript for its newest row.
    public private(set) var newestRequests = 0

    public var isFollowing = true {
        didSet { if isFollowing { unseenBelow = 0 } }
    }

    /// A look without reading: a preview marks nothing read and tells nobody it is there.
    public var readOnly = false

    private let client: ConversationClient
    private let drafts: DraftSync
    /// The read mark fixed when the chat opened, for "New messages".
    private var unreadAfter: Int64?
    private var markedRead: Int64 = 0
    private var markTask: Task<Void, Never>?
    private var typingUntil: [String: Date] = [:]
    private var typingTask: Task<Void, Never>?
    private var ownState = "active"
    private var pausedTask: Task<Void, Never>?
    private let now: () -> Date
    private var layoutCache: (revision: Int, rows: [TranscriptRow])?

    public init(chat: ChatID, client: ConversationClient, header: ChatHeader? = nil, drafts: DraftSync? = nil, now: @escaping () -> Date = Date.init) {
        self.chat = chat
        self.client = client
        self.window = TranscriptWindow(chat: chat, client: client)
        self.header = header ?? ChatHeader(title: chat.jid.split(separator: "@").first.map(String.init) ?? chat.jid)
        self.drafts = drafts ?? DraftSync(publish: { account, jid, text in
            await client.saveDraft(ChatID(account: account, jid: jid), text)
        })
        self.now = now
    }

    // MARK: Rows

    public var rows: [TranscriptRow] {
        if let layoutCache, layoutCache.revision == window.revision { return layoutCache.rows }
        let rows = TranscriptLayout.rows(window.messages, inRoom: header.isRoom, unreadAfter: unreadAfter)
        layoutCache = (window.revision, rows)
        return rows
    }

    /// The newest of our messages the peer has read, for the "seen" mark.
    public var lastReadByPeer: Int64? {
        guard let mark = header.readUpTo else { return nil }
        return window.messages.last { $0.sender.isMe && $0.key <= mark }?.key
    }

    // MARK: Following

    /// The newest page and the header, for a look; nothing followed.
    public func peek() async {
        readOnly = true
        header = await client.header(chat)
        await window.open()
    }

    /// Open the chat and follow it until the task is cancelled.
    public func run() async {
        // Followed before anything is read: what comes while the header and
        // the first page load (a message, the catch-up's end, back online)
        // is handled, not lost, and a first page that never comes back does
        // not keep the chat from its events.
        let events = client.events(chat)
        // The loads run in tasks of their own, so that the screen's task
        // cancelled as it settles (#25) leaves neither a stranger's header
        // (a roster read cancelled) nor an empty window that nothing asks
        // again; only the following ends with it.
        await Task { await self.load() }.value
        let opened = Task { await window.open() }
        for await event in events {
            await handle(event)
        }
        await opened.value
    }

    private func load() async {
        header = await client.header(chat)
        unreadAfter = header.ownReadUpTo
        markedRead = header.ownReadUpTo ?? 0
        drafts.setOpenChat(acc: chat.account, jid: chat.jid)
        let draft = await client.draft(chat)
        if composer.text.isEmpty, !draft.text.isEmpty {
            composer.text = draft.text
            _ = drafts.incoming(acc: chat.account, jid: chat.jid, text: draft.text, stamp: draft.date.map { $0.formatted(.iso8601) } ?? "", isOpen: false)
        }
    }

    /// The screen went away: the words go out at once, and we stop typing.
    public func close() {
        drafts.setOpenChat(acc: nil, jid: nil)
        setOwnState("inactive")
    }

    func handle(_ event: ConversationEvent) async {
        switch event {
        case .header(let new):
            header = new

        case .peerRead(let key):
            header.readUpTo = max(header.readUpTo ?? 0, key)

        case .roomNotice(let notice):
            self.notice = notice

        case .chatState(let nick, let state):
            setTyping(nick ?? "", state: state)

        case .new(let row):
            if !row.sender.isMe { setTyping(row.sender.isMe ? "" : (header.isRoom ? row.sender.name : ""), state: "gone") }
            let wasLast = window.messages.last?.key
            await window.handle(event)
            if window.messages.last?.key != wasLast, !isFollowing, !row.sender.isMe { unseenBelow += 1 }

        default:
            await window.handle(event)
        }
    }

    // MARK: Typing

    private func setTyping(_ who: String, state: String) {
        let at = now()
        switch state {
        case "composing": typingUntil[who] = at.addingTimeInterval(60)
        case "paused", "active": if typingUntil[who] != nil { typingUntil[who] = at.addingTimeInterval(3) }
        default: typingUntil[who] = nil
        }
        refreshTyping()
    }

    private func refreshTyping() {
        let at = now()
        typingUntil = typingUntil.filter { $0.value > at }
        let names = typingUntil.keys.sorted()
        if names != typing { typing = names }
        typingTask?.cancel()
        guard let next = typingUntil.values.min() else { return }
        typingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSince(at)) + 0.05))
            guard !Task.isCancelled else { return }
            self?.refreshTyping()
        }
    }

    // MARK: Composing

    /// The field changed by the person typing: the draft and our typing state follow.
    public func textChanged(_ text: String) {
        composer.text = text
        if case .edit = composer.mode { return }
        drafts.onText(acc: chat.account, jid: chat.jid, text: text)
        if text.isEmpty {
            setOwnState("active")
            return
        }
        setOwnState("composing")
        pausedTask?.cancel()
        pausedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.setOwnState("paused")
        }
    }

    private func setOwnState(_ state: String) {
        guard state != ownState else { return }
        ownState = state
        if state != "composing" { pausedTask?.cancel() }
        let client = client
        let chat = chat
        Task { await client.chatState(chat, state) }
    }

    public func reply(to message: MessageItem) {
        composer.mode = .reply(message)
    }

    public func startEditing(_ message: MessageItem) {
        composer.mode = .edit(message)
        composer.text = message.body
    }

    /// Esc: leave the reply or the edit (an edit gives the field back empty).
    public func cancelMode() {
        if case .edit = composer.mode { composer.text = "" }
        composer.mode = .new
    }

    /// The last message we sent, for ⌘↑ (edit it).
    public var lastOwnEditable: MessageItem? {
        window.messages.last { $0.sender.isMe && canEdit($0) }
    }

    /// Send what the composer holds: an edit, or words (with their reply)
    /// and the files. The composer empties at once and comes back on failure.
    /// `silent`: the other end announces it without a sound.
    public func send(silent: Bool = false, at: Date? = nil) async {
        let draft = composer
        guard draft.canSend else { return }
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        composer = Composer()
        isFollowing = true
        do {
            switch draft.mode {
            case .edit(let message):
                try await client.edit(chat, message, text)

            case .reply, .new:
                drafts.onSent(acc: chat.account, jid: chat.jid)
                setOwnState("active")
                if !draft.files.isEmpty {
                    try await client.sendFiles(chat, draft.files, text)
                } else {
                    var reply: Int64?
                    if case .reply(let message) = draft.mode { reply = message.key }
                    var outgoing = OutgoingText(text: text, reply: reply, mentions: mentions(in: text), silent: silent)
                    outgoing.linkPreview = draft.declinedPreview == nil || draft.declinedPreview != Self.firstLink(text)
                    outgoing.at = at
                    try await client.send(chat, outgoing)
                }
                if window.atTail == false { await window.resetToBottom() }
            }
        } catch {
            composer = draft
            self.error = error.localizedDescription
        }
    }

    // MARK: Stickers

    public private(set) var stickerPacks: [StickerPack] = []
    public private(set) var stickerCatalogue: [StickerPack] = []

    public func loadStickers() async {
        stickerPacks = await client.stickerPacks(chat.account)
    }

    public func loadCatalogue() async {
        do { stickerCatalogue = try await client.stickerCatalogue(chat.account) } catch { self.error = error.localizedDescription }
    }

    public func send(_ sticker: StickerPack.Sticker, from pack: StickerPack) async {
        isFollowing = true
        do { try await client.sendSticker(chat, pack.id, sticker.id) } catch { self.error = error.localizedDescription }
    }

    /// Take a pack in, or let one go; the list is read again either way.
    public func setHeld(_ pack: StickerPack, _ held: Bool) async {
        do {
            if held { try await client.importStickers(chat.account, pack.uri) } else { try await client.removeStickers(chat.account, pack.id) }
        } catch {
            self.error = error.localizedDescription
        }
        await loadStickers()
        if !stickerCatalogue.isEmpty { await loadCatalogue() }
    }

    // MARK: Scheduled messages

    /// The send menu offers a time: the chat's scheduler takes it, and
    /// nothing with files (they go now).
    public var canSchedule: Bool {
        header.canSchedule && composer.files.isEmpty && { if case .edit = composer.mode { false } else { true } }()
    }

    public private(set) var scheduledMessages: [ScheduledMessage] = []

    public func loadScheduled() async {
        do { scheduledMessages = try await client.scheduledMessages(chat) } catch { self.error = error.localizedDescription }
    }

    public func sendScheduledNow(_ message: ScheduledMessage) async {
        do { try await client.sendScheduledNow(chat, message.key) } catch { self.error = error.localizedDescription }
        await loadScheduled()
    }

    public func cancelScheduled(_ message: ScheduledMessage) async {
        do { try await client.cancelScheduled(chat, message.key) } catch { self.error = error.localizedDescription }
        await loadScheduled()
    }

    // MARK: A bot's buttons and replies (XEP-0439)

    /// A message's buttons to draw: not in a room (the backend refuses a
    /// press there), not under ours, a deleted or an encrypted one (a press
    /// would name the action in the clear).
    public func actions(of message: MessageItem) -> [QuickAction] {
        guard !header.isRoom, !message.sender.isMe, message.kind != .retracted, message.encryption == .none else { return [] }
        return message.actions
    }

    public func press(_ action: QuickAction, on message: MessageItem) async {
        do { try await client.selectAction(chat, message, action.id) } catch { self.error = error.localizedDescription }
    }

    /// The replies to offer over the composer: the newest received message's
    /// with words or buttons in it (XEP-0439's rule), none in a room.
    public var quickResponses: [QuickResponse] {
        guard !header.isRoom, header.lock == nil,
              let last = window.messages.last(where: { !$0.sender.isMe && (!$0.body.isEmpty || !$0.actions.isEmpty || !$0.responses.isEmpty) })
        else { return [] }
        return last.responses
    }

    /// A reply chosen: its value goes as an ordinary message.
    public func send(_ response: QuickResponse) async {
        do { try await client.send(chat, OutgoingText(text: response.value)) } catch { self.error = error.localizedDescription }
    }

    // MARK: The composer's link preview

    /// The words' first https link, while the setting attaches previews of
    /// ours: the chip offers its preview. Nothing is fetched until asked.
    public var previewLink: URL? {
        guard client.attachesLinkPreviews(), composer.files.isEmpty else { return nil }
        if case .edit = composer.mode { return nil }
        guard let url = Self.firstLink(composer.text), url != composer.declinedPreview else { return nil }
        return url
    }

    /// The preview fetched for `previewLink`, when asked.
    public private(set) var linkPreview: LinkPreview?
    public private(set) var isFetchingPreview = false

    public func showPreview() async {
        guard let url = previewLink, linkPreview?.url != url else { return }
        isFetchingPreview = true
        defer { isFetchingPreview = false }
        linkPreview = try? await client.previewLink(chat, url)
    }

    /// The cross: this link goes without a preview.
    public func declinePreview() {
        composer.declinedPreview = previewLink
    }

    /// The first https link in the words, trailing punctuation left off.
    nonisolated static func firstLink(_ text: String) -> URL? {
        for word in text.split(whereSeparator: \.isWhitespace) where word.lowercased().hasPrefix("https://") {
            let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}>\"'"))
            if let url = URL(string: trimmed), url.host != nil { return url }
        }
        return nil
    }

    public func sendVideoNote(_ file: URL, duration: TimeInterval) async {
        isFollowing = true
        do { try await client.sendVideoNote(chat, file, duration) } catch { self.error = error.localizedDescription }
    }

    public func sendVoice(_ file: URL, duration: TimeInterval) async {
        isFollowing = true
        do {
            try await client.sendVoice(chat, file, duration)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// `@nick` of a room's members, where the text names them.
    func mentions(in text: String) -> [Mention] {
        guard header.isRoom, !header.members.isEmpty else { return [] }
        let scalars = Array(text.unicodeScalars)
        var found: [Mention] = []
        for member in header.members where !member.isMe {
            let needle = Array("@\(member.nick)".unicodeScalars)
            guard needle.count <= scalars.count else { continue }
            var index = 0
            while index + needle.count <= scalars.count {
                if Array(scalars[index ..< index + needle.count]) == needle {
                    found.append(Mention(range: index + 1 ..< index + needle.count, target: "\(chat.jid)/\(member.nick)"))
                    index += needle.count
                } else {
                    index += 1
                }
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Members whose nick starts with what follows the last `@` being typed.
    public var mentionSuggestions: [Occupant] {
        guard header.isRoom, let at = composer.text.lastIndex(of: "@") else { return [] }
        let typed = composer.text[composer.text.index(after: at)...]
        guard !typed.contains(" "), at == composer.text.startIndex || composer.text[composer.text.index(before: at)].isWhitespace else { return [] }
        return header.members.filter { !$0.isMe && (typed.isEmpty || $0.nick.localizedStandardRange(of: typed)?.lowerBound == $0.nick.startIndex) }
    }

    /// Put the member's nick in place of the `@…` being typed.
    public func complete(_ member: Occupant) {
        guard let at = composer.text.lastIndex(of: "@") else { return }
        textChanged(String(composer.text[..<at]) + "@\(member.nick) ")
    }

    // MARK: Reading

    /// A row came into view: mark the newest incoming one seen as read, a
    /// moment later, so a fast scroll is one mark.
    public func saw(_ message: MessageItem) {
        guard !readOnly, !message.sender.isMe, message.key > markedRead else { return }
        markedRead = message.key
        markTask?.cancel()
        let key = message.key
        markTask = Task { [weak self, client, chat] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, self != nil else { return }
            await client.markRead(chat, key)
        }
    }

    /// The "down" button: at the tail it scrolls (the view's part), else the window goes back to the newest page.
    public func goToBottom() async {
        isFollowing = true
        if !window.atTail { await window.resetToBottom() }
    }

    /// The jump button: the newest page if it is not in the window, then
    /// the transcript scrolls to its end (`newestRequests`).
    public func jumpToNewest() async {
        await goToBottom()
        newestRequests += 1
    }

    // MARK: Acting on a message

    public func canReply(_ message: MessageItem) -> Bool {
        header.lock == nil && isSaid(message)
    }

    public func canEdit(_ message: MessageItem) -> Bool {
        guard message.sender.isMe, header.lock == nil else { return false }
        switch message.kind {
        case .text: return message.delivery != .failed
        case .media: return true
        default: return false
        }
    }

    public func canRetract(_ message: MessageItem) -> Bool {
        header.lock != .blocked && message.sender.isMe && message.kind != .retracted && isSaid(message)
    }

    public func canReact(_ message: MessageItem) -> Bool {
        header.lock == nil && isSaid(message) && message.delivery != .failed && message.delivery != .sending
    }

    public func canForward(_ message: MessageItem) -> Bool {
        switch message.kind {
        case .text, .media, .sticker, .location, .contact: true
        default: false
        }
    }

    public func canCopy(_ message: MessageItem) -> Bool {
        !message.body.isEmpty && message.kind != .retracted
    }

    private func isSaid(_ message: MessageItem) -> Bool {
        switch message.kind {
        case .retracted, .notice, .unreadable, .call: false
        default: true
        }
    }

    public func react(_ emoji: String, to message: MessageItem) async {
        do {
            try await client.react(chat, message, emoji)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Our vote, replacing the last; none takes it back.
    public func vote(_ choices: [Int], in poll: Poll) async {
        guard !poll.id.isEmpty else { return }
        do { try await client.vote(chat, poll.id, choices) } catch { self.error = error.localizedDescription }
    }

    public func close(_ poll: Poll) async {
        guard !poll.id.isEmpty else { return }
        do { try await client.closePoll(chat, poll.id) } catch { self.error = error.localizedDescription }
    }

    /// A retracted message has nothing to pin, nor a logged call or a notice.
    public func canPin(_ message: MessageItem) -> Bool { isSaid(message) }

    public func isPinned(_ key: Int64) -> Bool { header.pinned.contains { $0.key == key && $0.own } }

    public func setPinned(_ key: Int64, _ pinned: Bool) async {
        do {
            try await client.setPinned(chat, key, pinned)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Pinned for everyone: in a 1:1 chat either of us while we see each
    /// other's status (libtacky refuses otherwise, and says why), in a room
    /// a moderator, an admin or the owner. Not in the chat with ourselves.
    public func canPinForEveryone(_ message: MessageItem) -> Bool {
        canPin(message) && !message.rowID.isEmpty && mayPinForEveryone
    }

    /// The same rule for unpinning, whoever pinned it.
    public var mayPinForEveryone: Bool {
        guard !header.isSelf, header.lock == nil else { return false }
        if header.isRoom { return header.members.first(where: \.isMe).map { $0.rank <= .moderator } ?? false }
        return !header.stranger
    }

    public func isPinnedForEveryone(_ key: Int64) -> Bool { header.pinned.contains { $0.key == key && $0.shared } }

    public func setPinnedForEveryone(_ rowID: String, _ pinned: Bool) async {
        do {
            try await client.setSharedPin(chat, rowID, pinned)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A stored row can go from this device; a send still on its way is stopped.
    public func canDeleteForMe(_ message: MessageItem) -> Bool { !message.rowID.isEmpty }

    public func deleteForMe(_ messages: [MessageItem]) async {
        let rows = messages.filter(canDeleteForMe)
        guard !rows.isEmpty else { return }
        do {
            try await client.deleteForMe(chat, rows)
        } catch {
            self.error = error.localizedDescription
        }
    }

    public func retract(_ message: MessageItem) async { await client.retract(chat, message) }
    public func forward(_ message: MessageItem, to target: ChatID) async { await client.forward(chat, message, target) }
    public func revisions(of message: MessageItem) async -> [Revision] { (try? await client.revisions(chat, message)) ?? [] }
    public func readers(of message: MessageItem) async -> [String] { await client.readers(chat, message) }
    public func setEncrypted(_ on: Bool) async { await client.setEncrypted(chat, on) }

    public func accept(_ message: MessageItem) async {
        do { try await client.acceptInvitation(chat, message) } catch { self.error = error.localizedDescription }
    }

    public func decline(_ message: MessageItem) async {
        do { try await client.declineInvitation(chat, message) } catch { self.error = error.localizedDescription }
    }

    public func addContact() async {
        do { try await client.addContact(chat) } catch { self.error = error.localizedDescription }
    }

    public func block() async {
        do { try await client.block(chat) } catch { self.error = error.localizedDescription }
    }

    public func reportSpam() async {
        do { try await client.reportSpam(chat) } catch { self.error = error.localizedDescription }
    }

    // MARK: Searching

    public var searchQuery = ""
    public private(set) var searchHits: [MessageHit] = []

    /// This chat's messages with the words, once typing pauses.
    public func search() async {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchHits = []
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        searchHits = (try? await client.search(chat, query)) ?? []
    }

    // MARK: Selecting

    public func toggleSelected(_ message: MessageItem) {
        var chosen = selection ?? []
        if chosen.remove(message.key) == nil { chosen.insert(message.key) }
        selection = chosen
    }

    public var selectedMessages: [MessageItem] {
        guard let selection else { return [] }
        return window.messages.filter { selection.contains($0.key) }
    }

    /// Delete for everyone what we may of the selection.
    public func retractSelected() async {
        for message in selectedMessages where canRetract(message) {
            await client.retract(chat, message)
        }
        selection = nil
    }

    /// Delete the selection from this device.
    public func deleteSelectedForMe() async {
        await deleteForMe(selectedMessages)
        selection = nil
    }

    // MARK: Media

    public func media(_ message: MessageItem, _ index: Int) async -> MediaState { await client.media(chat, message, index) }
    public func mediaChanges(_ message: MessageItem, _ index: Int) -> AsyncStream<MediaState> { client.mediaChanges(chat, message, index) }
    public func fetchMedia(_ message: MessageItem, _ index: Int) async { await client.fetchMedia(chat, message, index) }
}

// MARK: Rooms, calls, failed sends

public extension ConversationModel {
    /// "Mention" on a room message: `@nick ` at the end of the words.
    func mention(_ nick: String) {
        let text = composer.text
        let gap = text.isEmpty || text.last?.isWhitespace == true ? "" : " "
        textChanged(text + gap + "@\(nick) ")
    }

    /// Where a room message's author can be written to alone: their real
    /// address, when the room shows it.
    func privateAddress(of message: MessageItem) -> String? {
        guard header.isRoom, !message.sender.isMe else { return nil }
        return header.members.first { $0.nick == message.sender.name && !$0.isMe }?.jid
    }

    func canResend(_ message: MessageItem) -> Bool {
        header.lock != .blocked && message.sender.isMe && message.delivery == .failed
    }

    /// A failed send OMEMO could not wrap: "Send without encryption".
    func canSendPlaintext(_ message: MessageItem) -> Bool {
        canResend(message) && message.encryptFailed && message.encryption == .omemo
    }

    /// The header's call buttons: a 1:1 with someone else, online, not blocked.
    var canCall: Bool {
        header.callable && !header.isRoom && !header.isSelf && header.lock == nil && window.isOnline
    }

    /// A room's phone: into its call going on, or a new one.
    var canGroupCall: Bool {
        header.isRoom && header.lock == nil && window.isOnline && header.roomCall?.joined != true
    }

    /// The composer offers the file picker ("Access from Files").
    var filesAllowed: Bool { client.filesAllowed() }

    /// The message field takes the focus when the chat opens: the setting
    /// says so and there is a field to type in (not a blocked or left chat).
    public var focusesOnOpen: Bool { client.focusesOnOpen() && header.lock == nil && selection == nil }

    func resend(_ message: MessageItem) async {
        guard canResend(message) else { return }
        await client.resend(chat, message)
    }

    func sendPlaintext(_ message: MessageItem) async {
        guard canSendPlaintext(message) else { return }
        await client.sendPlaintext(chat, message)
    }

    func unblock() async {
        do { try await client.unblock(chat) } catch { self.error = error.localizedDescription }
    }

    /// Back into the room we are out of; a nick or a password when the refusal asked.
    func rejoin(nick: String? = nil, password: String? = nil) async {
        do { try await client.rejoin(chat, nick, password) } catch { self.error = error.localizedDescription }
    }

    func groupCall(video: Bool) async {
        guard canGroupCall else { return }
        do { try await client.groupCall(chat, video) } catch { self.error = error.localizedDescription }
    }
}
