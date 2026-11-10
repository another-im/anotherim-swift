import Foundation

/// The PEP half of drafts (NOTIFY.md §3), rule for rule the JS client's
/// `state/draft-sync.ts`: a chat's words go out through `chats draft` after
/// `DRAFT_SYNC_MS` without a keystroke, at once when the chat is left or the
/// app resigns active or goes to the background, never more often than that
/// per chat and only when the text changed since the last publish; an
/// emptied field publishes the retraction the same way. A draft from another
/// device (`chats Draft`, or the row's `draft` field) is applied when the
/// chat is not the open one, or its last local edit is older than
/// `DRAFT_SYNC_MS`, and the incoming stamp is newer than that edit;
/// otherwise the local words win and go out on the next quiet moment. A
/// send resets what is remembered as published and publishes nothing (the
/// backend retracts the draft in `message send`).
///
/// The class holds the texts it was told about, keyed by account and chat,
/// so it can be shared by every chat of the app or owned by one screen. The
/// clock and the timer are injectable (`DraftSyncScheduling`) so the tests
/// need not wait three seconds.
@MainActor
final class DraftSync {
    /// The quiet period, in milliseconds; one constant per client (NOTIFY.md §3).
    static let DRAFT_SYNC_MS = 3000

    typealias Publish = @MainActor @Sendable (_ acc: String, _ jid: String, _ text: String) async -> Void

    private struct Key: Hashable {
        let acc: String
        let jid: String
    }

    private let publish: Publish
    private let scheduling: DraftSyncScheduling
    private let quiet: TimeInterval

    private var texts: [Key: String] = [:]
    private var published: [Key: String] = [:]
    private var lastEdit: [Key: Date] = [:]
    /// The newest stamp applied from another device, per chat: an older
    /// one heard after it is stale (anotherim-js `#applied`).
    private var applied: [Key: Date] = [:]
    private var timers: [Key: DraftSyncTimerHandle] = [:]
    private var applying = false

    /// The chat whose composer is on screen; `nil` when none is.
    private var openKey: Key?

    /// `publish` sends `chats draft {acc, jid, text}`; an empty `text` retracts.
    init(
        publish: @escaping Publish,
        scheduling: DraftSyncScheduling = .live,
        quietMilliseconds: Int = DraftSync.DRAFT_SYNC_MS
    ) {
        self.publish = publish
        self.scheduling = scheduling
        quiet = TimeInterval(quietMilliseconds) / 1000
    }

    // MARK: - The open chat

    /// Tell the rule which chat is being typed in. Leaving one flushes it at once.
    func setOpenChat(acc: String?, jid: String?) {
        let next: Key? = if let acc, let jid, !acc.isEmpty, !jid.isEmpty { Key(acc: acc, jid: jid) } else { nil }
        guard next != openKey else { return }
        let previous = openKey
        openKey = next
        if let previous {
            flush(acc: previous.acc, jid: previous.jid)
        }
    }

    // MARK: - Hooks

    /// The composer's text changed by a local edit.
    func onText(acc: String, jid: String, text: String) {
        let key = Key(acc: acc, jid: jid)
        texts[key] = text
        guard !applying else { return }
        lastEdit[key] = scheduling.now()
        timers[key]?.cancel()
        timers[key] = scheduling.schedule(quiet) { [weak self] in
            self?.flush(acc: acc, jid: jid)
        }
    }

    /// A message went out of the chat: the backend retracts the draft, this
    /// only forgets what it remembers as published.
    func onSent(acc: String, jid: String) {
        let key = Key(acc: acc, jid: jid)
        timers[key]?.cancel()
        timers[key] = nil
        texts[key] = ""
        published[key] = ""
    }

    /// Publish the chat's words now, if they differ from what was published.
    func flush(acc: String, jid: String) {
        let key = Key(acc: acc, jid: jid)
        timers[key]?.cancel()
        timers[key] = nil
        let text = texts[key] ?? ""
        guard text != (published[key] ?? "") else { return }
        published[key] = text
        let publish = publish
        Task { @MainActor in
            await publish(acc, jid, text)
        }
    }

    /// Every chat with a pending timer: the app resigning active or going to the background.
    func flushAll() {
        for key in Array(timers.keys) {
            flush(acc: key.acc, jid: key.jid)
        }
    }

    /// A draft from another device (`chats Draft`, or the chat row's
    /// `draft`/`draft_ts`). Returns the text to show when the rule applies it,
    /// `nil` when the local words win.
    @discardableResult
    func incoming(acc: String, jid: String, text: String, stamp: String) -> String? {
        let key = Key(acc: acc, jid: jid)
        return incoming(key: key, text: text, stamp: stamp, isOpen: key == openKey)
    }

    /// The same rule with the "is this chat's composer on screen" answer
    /// given outright, for a caller (or a test) that does not use `setOpenChat`.
    @discardableResult
    func incoming(acc: String, jid: String, text: String, stamp: String, isOpen: Bool) -> String? {
        incoming(key: Key(acc: acc, jid: jid), text: text, stamp: stamp, isOpen: isOpen)
    }

    /// A retraction comes with no stamp (libtacky's `chats <Draft>` with
    /// `ts 0`, a send on another device): it is as new as anything heard
    /// before it and is not held against a local edit, only against typing
    /// now in the open chat, as anotherim-js `#incoming` has it. Read as
    /// 1970 it lost to every edit, so a draft sent elsewhere stayed here.
    private func incoming(key: Key, text: String, stamp: String, isOpen: Bool) -> String? {
        let stampDate = DraftSync.date(fromStamp: stamp)
        if let stampDate {
            if let newest = applied[key], stampDate < newest { return nil }
            applied[key] = stampDate
        }
        if text == (texts[key] ?? "") {
            published[key] = text
            return nil
        }
        let edited = lastEdit[key]
        if let edited, let stampDate, stampDate <= edited {
            return nil
        }
        let now = scheduling.now()
        if isOpen, let edited, now.timeIntervalSince(edited) < quiet {
            return nil
        }
        timers[key]?.cancel()
        timers[key] = nil
        applying = true
        texts[key] = text
        applying = false
        published[key] = text
        return text
    }

    /// What was last published (or applied) for the chat, for tests and the list.
    func published(acc: String, jid: String) -> String {
        published[Key(acc: acc, jid: jid)] ?? ""
    }

    /// The text this holds for the chat (what the composer should show).
    func text(acc: String, jid: String) -> String {
        texts[Key(acc: acc, jid: jid)] ?? ""
    }

    /// Whether a publish timer is pending for the chat (for tests).
    func isPending(acc: String, jid: String) -> Bool {
        timers[Key(acc: acc, jid: jid)] != nil
    }

    /// An RFC 3339 stamp, or seconds, milliseconds or microseconds since the
    /// epoch; `nil` when unreadable or 0 (a retraction's: no stamp).
    /// libtacky stamps a draft in microseconds (chatsync.tcl, `clock
    /// microseconds`); read as milliseconds that put it some fifty thousand
    /// years ahead of every edit typed here, so another device's older
    /// draft always won (anotherim-js `stampMs`).
    static func date(fromStamp stamp: String) -> Date? {
        let trimmed = stamp.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let number = Double(trimmed) {
            guard number > 0 else { return nil }
            if number > 1e14 { return Date(timeIntervalSince1970: number / 1_000_000) }
            if number > 1e12 { return Date(timeIntervalSince1970: number / 1000) }
            return Date(timeIntervalSince1970: number)
        }
        return dateFromWireStamp(.string(trimmed))
    }
}

/// A scheduled callback that can be cancelled.
struct DraftSyncTimerHandle: Sendable {
    let cancel: @MainActor @Sendable () -> Void
}

/// The clock and the timer `DraftSync` runs on; `.live` is the wall clock and
/// `Task.sleep`, a test supplies its own.
struct DraftSyncScheduling: Sendable {
    let now: @MainActor @Sendable () -> Date
    let schedule: @MainActor @Sendable (_ after: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) -> DraftSyncTimerHandle

    static let live = DraftSyncScheduling(
        now: { Date() },
        schedule: { delay, body in
            let task = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
                guard !Task.isCancelled else { return }
                body()
            }
            return DraftSyncTimerHandle(cancel: { task.cancel() })
        }
    )
}

extension ChatEntry {
    /// Whether the row has a `draft` key at all: `draft` reads a missing
    /// one as "", which is also how a taken-back draft is said.
    var carriesDraft: Bool {
        raw.object?["draft"] != nil
    }
}
