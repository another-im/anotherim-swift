import AnotherModels
import Foundation
import Observation

/// The open chat's window of history, as anotherim-js's `state/history.ts`
/// keeps it (and the Qt client's `ChatModel` before it), with what the old
/// Swift window got wrong put right.
///
/// The window grows both ways a page at a time, one request per direction
/// out at once. A direction that failed stays quiet until `retry` (the
/// transcript asks on every scroll; an unreachable archive would cost a
/// request a frame), and coming back online is that retry, never a reload.
///
/// `atTail` says the window holds the chat's newest row. A live row is
/// added only then: off the tail it would become the cursor of the next
/// newer page and leave the rows between unfetched for ever. The tail is
/// the newest row of the latest page and of every `Tail` since, so a window
/// that jumped away in a quiet chat finds its way back by paging.
///
/// Every change says what it was (`change`), so the transcript knows a page
/// above from a page below without guessing from its first row.
@MainActor
@Observable
public final class TranscriptWindow {
    public static let highlightTime: Duration = .milliseconds(1600)

    /// What the last change to `messages` was, for the transcript's scrolling.
    public enum Change: Equatable, Sendable {
        case none
        /// A new window: the latest page, or a jump's.
        case reset
        /// Older rows above; keep the row that was first where it was.
        case prepended(firstBefore: String)
        /// Newer rows below.
        case appended
        /// Rows changed where they are.
        case inPlace
    }

    public private(set) var messages: [MessageItem] = []
    public private(set) var atTail = true
    public private(set) var isLoadingOlder = false
    public private(set) var olderExhausted = false
    /// Why the first or an older page failed; nil when nothing did.
    public private(set) var loadError: String?
    public private(set) var isCatchingUp = false
    public private(set) var isOnline = true
    /// The row a jump landed on, lit for a moment.
    public private(set) var highlight: Int64?
    /// A jump found nothing (the message is not stored).
    public var jumpMissed = false
    public private(set) var change = Change.none
    /// Moves with every change, so a view can follow one with `onChange`.
    public private(set) var revision = 0
    /// Where the last jump landed, for the transcript to scroll to.
    public private(set) var jumpedTo: (key: Int64, revision: Int)?

    /// While the transcript is moving (a fling), a page above waits here and
    /// goes in once it stops: rows put in under a running deceleration move
    /// the reader by the page (measured on iOS 18 and 26).
    public var holdsOlder = false {
        didSet {
            if !holdsOlder, let page = heldOlder {
                heldOlder = nil
                landOlder(page)
            }
        }
    }

    private var heldOlder: [MessageItem]?

    /// Told of each change as it is made, before anything is drawn: where a
    /// view must act in the same turn (put the reader's row back after a
    /// page above, on iOS 18).
    @ObservationIgnored public var willShow: ((Change) -> Void)?

    public let chat: ChatID
    private let client: ConversationClient
    private var inflight: [HistoryDirection: Int] = [:]
    private var generation = 0
    private var failed = Set<HistoryDirection>()
    private var failedJump: JumpTarget?
    private var tailKey: Int64?
    /// The newest row the store vouched for (a page, or live with no catch-up open).
    private var synced: Int64 = 0
    /// Peer receipts that came during a catch-up, applied at its end in one redraw.
    private var heldDeliveries: [Int64: DeliveryChange] = [:]
    private var chatCaughtUp = false
    private var fade: Task<Void, Never>?

    public init(chat: ChatID, client: ConversationClient) {
        self.chat = chat
        self.client = client
    }

    // MARK: Asking

    /// The newest page; the screen opening.
    public func open() async {
        await issue(.initial)
    }

    public func loadOlder() async {
        guard !messages.isEmpty, !failed.contains(.older), !olderExhausted, heldOlder == nil else { return }
        await issue(.older)
    }

    /// Page forward; nothing while at the tail.
    public func loadNewer() async {
        guard !messages.isEmpty, !failed.contains(.newer), !atTail else { return }
        await issue(.newer)
    }

    /// Ask the failed directions again: Retry, and every reconnect.
    public func retry() async {
        let directions = failed
        if let target = failedJump {
            await jump(to: target)
            return
        }
        if directions.contains(.initial) { await issue(.initial) }
        guard !messages.isEmpty else { return }
        if directions.contains(.fresh) { await refresh() }
        if directions.contains(.older) { await issue(.older) }
        if directions.contains(.newer) { await issue(.newer) }
    }

    /// Back to the newest page after a jump left the tail. The rows stay on
    /// screen until it lands.
    public func resetToBottom() async {
        await cancelAll()
        synced = 0
        await issue(.fresh)
    }

    /// Land on a message: lit where it is, else the window becomes the page
    /// around it. A jump is the newest instruction; every other request yields.
    public func jump(to target: JumpTarget) async {
        if case .key(let key) = target, messages.contains(where: { $0.key == key }) {
            land(on: key)
            return
        }
        if case .reply(let row) = target, let key = row.reply?.key, messages.contains(where: { $0.key == key }) {
            land(on: key)
            return
        }
        await cancelAll()
        failedJump = nil
        let generation = start(.jump)
        do {
            let result = try await client.jump(chat, target)
            guard inflight[.jump] == generation else { return }
            finish(.jump)
            guard let anchor = result.anchor else {
                jumpMissed = true
                return
            }
            if !messages.contains(where: { $0.key == anchor }) {
                synced = 0
                messages = Self.sorted(result.messages)
                atTail = result.reachesNewest || (tailKey != nil && messages.last?.key == tailKey)
                olderExhausted = result.reachesOldest
                if atTail { synced = messages.last?.key ?? 0 }
                changed(.reset)
            }
            land(on: anchor)
        } catch {
            guard inflight[.jump] == generation else { return }
            inflight[.jump] = nil
            failedJump = target
            loadError = error.localizedDescription
            syncLoading()
        }
    }

    /// Light a row for a moment and tell the transcript to go there.
    private func land(on key: Int64) {
        highlight = key
        revision += 1
        jumpedTo = (key, revision)
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(for: Self.highlightTime)
            guard !Task.isCancelled else { return }
            self?.highlight = nil
        }
    }

    // MARK: Requests

    private func issue(_ direction: HistoryDirection) async {
        guard inflight[direction] == nil else { return }
        failed.remove(direction)
        let page: HistoryPage
        switch direction {
        case .older: page = .before(messages.first?.key ?? 0)
        case .newer: page = .after(messages.last?.key ?? 0)
        case .catchUp: page = .after(synced)
        case .initial, .fresh, .jump: page = .latest
        }
        let generation = start(direction)
        do {
            let rows = try await client.history(chat, page, direction)
            guard inflight[direction] == generation else { return }
            finish(direction)
            await landed(direction, rows)
        } catch {
            guard inflight[direction] == generation else { return }
            fail(direction, error)
        }
    }

    private func landed(_ direction: HistoryDirection, _ page: [MessageItem]) async {
        switch direction {
        case .fresh:
            swapIn(page)
            return

        case .catchUp:
            // A page that stops short of the tail has a hole after it: read the newest again instead.
            if let newest = page.map(\.key).max(), newest != tailKey {
                await refresh()
                return
            }

        default:
            break
        }
        if direction == .older {
            if holdsOlder { heldOlder = page } else { landOlder(page) }
            return
        }
        apply(page, vouched: true)
        switch direction {
        case .initial:
            atTail = true
            olderExhausted = false
            tailKey = max(tailKey ?? 0, page.map(\.key).max() ?? 0)
            // A new window even when live rows came before it.
            changed(.reset)

        case .newer:
            if let tailKey, messages.last?.key == tailKey { atTail = true }
            if page.isEmpty { atTail = true }

        default:
            break
        }
    }

    /// A page above goes in, said as such; an empty one says the archive is dry.
    private func landOlder(_ page: [MessageItem]) {
        let before = messages.count
        let firstBefore = messages.first?.id
        apply(page, vouched: true, quiet: true)
        if messages.count == before {
            olderExhausted = true
        } else if let firstBefore {
            changed(.prepended(firstBefore: firstBefore))
        }
    }

    /// The newest page again, with the window left on screen until it lands.
    private func refresh() async {
        for direction in [HistoryDirection.initial, .older, .newer, .catchUp, .fresh] {
            await cancel(direction)
        }
        await issue(.fresh)
    }

    /// The newest page takes the window's place in one change. A row newer
    /// than it stays (it landed live meanwhile); one older goes, as a gap may
    /// follow it; an empty page leaves the window alone.
    private func swapIn(_ page: [MessageItem]) {
        let rows = Self.sorted(page)
        guard let top = rows.last?.key, let bottom = rows.first?.key else {
            if messages.isEmpty { atTail = true }
            return
        }
        let newer = messages.filter { $0.key > top }
        let dropped = messages.first.map { $0.key < bottom } ?? false
        let firstBefore = messages.first?.id
        messages = rows + newer
        synced = top
        tailKey = max(tailKey ?? 0, top)
        atTail = true
        if dropped { olderExhausted = false }
        changed(firstBefore == nil || dropped ? .reset : .appended)
    }

    private func start(_ direction: HistoryDirection) -> Int {
        generation += 1
        inflight[direction] = generation
        syncLoading()
        return generation
    }

    private func finish(_ direction: HistoryDirection) {
        inflight[direction] = nil
        if failed.remove(direction) != nil, failed.isEmpty { loadError = nil }
        if failed.isEmpty, failedJump == nil { loadError = nil }
        syncLoading()
    }

    /// A failed direction is not "nothing more": it is marked, and waits.
    private func fail(_ direction: HistoryDirection, _ error: any Error) {
        inflight[direction] = nil
        // A request whose task was cancelled did not fail: the next scroll asks again.
        guard !(error is CancellationError) else { return syncLoading() }
        failed.insert(direction)
        if direction == .initial || direction == .older { loadError = error.localizedDescription }
        syncLoading()
    }

    private func cancel(_ direction: HistoryDirection) async {
        guard inflight.removeValue(forKey: direction) != nil else { return }
        await client.cancel(chat, direction)
    }

    private func cancelAll() async {
        for direction in HistoryDirection.allCases {
            await cancel(direction)
        }
        failed.removeAll()
        loadError = nil
        syncLoading()
    }

    private func syncLoading() {
        let loading = inflight[.initial] != nil || inflight[.older] != nil
        if loading != isLoadingOlder { isLoadingOlder = loading }
    }

    // MARK: Events

    /// One event of the chat.
    public func handle(_ event: ConversationEvent) async {
        switch event {
        case .new(let row):
            // Off the tail it would skip unfetched rows; the store has it, paging brings it.
            guard atTail, runFits(row) else { return }
            apply([row], vouched: !isCatchingUp)

        case .edited(let row):
            // Only a row the window holds: one outside would become a page's cursor.
            guard messages.contains(where: { $0.key == row.key }) else { return }
            apply([row], vouched: !isCatchingUp)

        case .removed(let key):
            remove { $0.key == key }

        case .deleted(let ids):
            let ids = Set(ids)
            remove { ids.contains($0.rowID) }

        case .delivery(let key, let delivery):
            if isCatchingUp, delivery.server == nil, delivery.failReason == nil {
                heldDeliveries[key] = delivery
                return
            }
            patch(key) {
                $0.delivery = delivery.applied(to: $0.delivery)
                if let leftOut = delivery.leftOut { $0.leftOut = leftOut }
                if delivery.server != nil {
                    $0.failReason = delivery.failReason.flatMap { $0.isEmpty ? nil : $0 }
                    $0.encryptFailed = delivery.encryptFailed
                }
            }

        case .reactions(let key, let reactions):
            patch(key) { $0.reactions = reactions }

        case .confirmed(let key, let newKey, let delivery):
            confirmed(key, newKey: newKey, delivery)

        case .retracted(let key):
            patch(key) {
                $0.kind = .retracted
                $0.body = ""
                $0.attachments = []
                $0.styled = nil
                $0.links = []
            }

        case .tail(let key):
            tailKey = key
            if !atTail, messages.last?.key == key { atTail = true }

        case .catchUpStarted:
            chatCaughtUp = false
            isCatchingUp = true

        case .catchUpDone(let stored, let ofChat):
            releaseHeld()
            isCatchingUp = false
            // The account's close after this chat's own adds nothing.
            if !ofChat, chatCaughtUp {
                chatCaughtUp = false
                return
            }
            if ofChat { chatCaughtUp = true }
            await reconcile(stored: stored)

        case .online(let online):
            isOnline = online
            if online { await retry() }

        case .cleared:
            messages = []
            atTail = true
            olderExhausted = true
            synced = 0
            changed(.reset)

        case .chatState, .header, .peerRead, .roomNotice:
            break
        }
    }

    /// A catch-up stores without `New`: a window at the tail checks itself.
    /// One that stored anything reads the newest page again (rows stay):
    /// what it stored may sit beneath rows already shown.
    private func reconcile(stored: Int) async {
        guard atTail else { return }
        if stored > 0, !messages.isEmpty {
            await refresh()
            return
        }
        if inflight[.newer] != nil || inflight[.catchUp] != nil || inflight[.fresh] != nil { return }
        if messages.isEmpty || synced == 0 {
            await issue(.initial)
            return
        }
        if let tailKey, synced == tailKey { return }
        await issue(.catchUp)
    }

    /// A pending send stored under a new stamp: the row is re-keyed and sorted again.
    private func confirmed(_ key: Int64, newKey: Int64, _ delivery: DeliveryChange) {
        guard let index = messages.firstIndex(where: { $0.key == key }) else { return }
        var row = messages[index]
        row.delivery = delivery.applied(to: row.delivery)
        guard newKey != 0, newKey != key else {
            messages[index] = row
            changed(.inPlace)
            return
        }
        row.key = newKey
        row.date = Date(microseconds: newKey)
        messages.remove(at: index)
        Self.insert(row, into: &messages)
        changed(.inPlace)
    }

    /// A day's unreadable run comes again whenever more is counted into it;
    /// only one inside the window is drawn (one above it would become the
    /// next older page's cursor). One shown is always updated.
    private func runFits(_ row: MessageItem) -> Bool {
        guard case .unreadable = row.kind else { return true }
        if messages.contains(where: { $0.key == row.key }) { return true }
        guard let first = messages.first, let last = messages.last else { return atTail }
        if row.key < first.key { return false }
        return row.key <= last.key || atTail
    }

    private func releaseHeld() {
        guard !heldDeliveries.isEmpty else { return }
        let held = heldDeliveries
        heldDeliveries = [:]
        var touched = false
        for index in messages.indices {
            if let change = held[messages[index].key] {
                messages[index].delivery = change.applied(to: messages[index].delivery)
                touched = true
            }
        }
        if touched { changed(.inPlace) }
    }

    // MARK: Rows

    /// Upsert a batch: a row shown is replaced where it is, a new one sorted in.
    private func apply(_ batch: [MessageItem], vouched: Bool, quiet: Bool = false) {
        guard !batch.isEmpty else { return }
        let wasLast = messages.last?.key ?? .min
        var grew = false
        for row in batch where row.key != 0 {
            if let index = messages.firstIndex(where: { $0.key == row.key }) {
                messages[index] = row
            } else {
                Self.insert(row, into: &messages)
                grew = true
                if vouched { synced = max(synced, row.key) }
            }
        }
        if quiet {
            return
        } else if !grew {
            changed(.inPlace)
        } else if batch.allSatisfy({ $0.key > wasLast }) {
            changed(.appended)
        } else {
            changed(.inPlace)
        }
    }

    private func patch(_ key: Int64, _ edit: (inout MessageItem) -> Void) {
        guard let index = messages.firstIndex(where: { $0.key == key }) else { return }
        edit(&messages[index])
        changed(.inPlace)
    }

    private func remove(_ which: (MessageItem) -> Bool) {
        let before = messages.count
        messages.removeAll(where: which)
        if messages.count != before { changed(.inPlace) }
    }

    private func changed(_ change: Change) {
        self.change = change
        revision += 1
        willShow?(change)
    }

    /// Into an ascending list, replacing a row already there: a `New` and a
    /// page are two reports of one row, and they race.
    static func insert(_ row: MessageItem, into rows: inout [MessageItem]) {
        if let index = rows.firstIndex(where: { $0.key == row.key }) {
            rows[index] = row
            return
        }
        var index = rows.endIndex
        while index > rows.startIndex, rows[index - 1].key > row.key { index -= 1 }
        rows.insert(row, at: index)
    }

    static func sorted(_ rows: [MessageItem]) -> [MessageItem] {
        var out: [MessageItem] = []
        for row in rows where row.key != 0 { insert(row, into: &out) }
        return out
    }
}
