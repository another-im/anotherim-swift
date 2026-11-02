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
/// Moved from the old chat screen for the UI redesign, phase 3; the old
/// screen uses it from here until it goes.
///
/// The class holds the texts it was told about, keyed by account and chat,
/// so it can be shared by every chat of the app or owned by one screen. The
/// clock and the timer are injectable (`DraftSyncScheduling`) so the tests
/// need not wait three seconds.
@MainActor
public final class DraftSync {
    /// The quiet period, in milliseconds; one constant per client (NOTIFY.md §3).
    public static let DRAFT_SYNC_MS = 3000

    public typealias Publish = @MainActor @Sendable (_ acc: String, _ jid: String, _ text: String) async -> Void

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
    private var timers: [Key: DraftSyncTimerHandle] = [:]
    private var applying = false

    /// The chat whose composer is on screen; `nil` when none is.
    private var openKey: Key?

    /// `publish` sends `chats draft {acc, jid, text}`; an empty `text` retracts.
    public init(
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
    public func setOpenChat(acc: String?, jid: String?) {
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
    public func onText(acc: String, jid: String, text: String) {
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
    public func onSent(acc: String, jid: String) {
        let key = Key(acc: acc, jid: jid)
        timers[key]?.cancel()
        timers[key] = nil
        texts[key] = ""
        published[key] = ""
    }

    /// Publish the chat's words now, if they differ from what was published.
    public func flush(acc: String, jid: String) {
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
    public func flushAll() {
        for key in Array(timers.keys) {
            flush(acc: key.acc, jid: key.jid)
        }
    }

    /// A draft from another device (`chats Draft`, or the chat row's
    /// `draft`/`draft_ts`). Returns the text to show when the rule applies it,
    /// `nil` when the local words win.
    @discardableResult
    public func incoming(acc: String, jid: String, text: String, stamp: String) -> String? {
        let key = Key(acc: acc, jid: jid)
        return incoming(key: key, text: text, stamp: stamp, isOpen: key == openKey)
    }

    /// The same rule with the "is this chat's composer on screen" answer
    /// given outright, for a caller (or a test) that does not use `setOpenChat`.
    @discardableResult
    public func incoming(acc: String, jid: String, text: String, stamp: String, isOpen: Bool) -> String? {
        incoming(key: Key(acc: acc, jid: jid), text: text, stamp: stamp, isOpen: isOpen)
    }

    private func incoming(key: Key, text: String, stamp: String, isOpen: Bool) -> String? {
        if text == (texts[key] ?? "") {
            published[key] = text
            return nil
        }
        let edited = lastEdit[key]
        if let edited, let stampDate = DraftSync.date(fromStamp: stamp), stampDate <= edited {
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
    public func published(acc: String, jid: String) -> String {
        published[Key(acc: acc, jid: jid)] ?? ""
    }

    /// The text this holds for the chat (what the composer should show).
    public func text(acc: String, jid: String) -> String {
        texts[Key(acc: acc, jid: jid)] ?? ""
    }

    /// Whether a publish timer is pending for the chat (for tests).
    public func isPending(acc: String, jid: String) -> Bool {
        timers[Key(acc: acc, jid: jid)] != nil
    }

    /// An RFC 3339 stamp, or seconds/milliseconds since the epoch; `nil` when unreadable.
    public static func date(fromStamp stamp: String) -> Date? {
        let trimmed = stamp.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let number = Double(trimmed) {
            // Milliseconds when it is too big to be seconds (the JS rule's 1e12).
            return number > 1e12 ? Date(timeIntervalSince1970: number / 1000) : Date(timeIntervalSince1970: number)
        }
        return (try? Date(trimmed, strategy: .iso8601))
            ?? (try? Date(trimmed, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

/// A scheduled callback that can be cancelled.
public struct DraftSyncTimerHandle: Sendable {
    public let cancel: @MainActor @Sendable () -> Void

    public init(cancel: @escaping @MainActor @Sendable () -> Void) {
        self.cancel = cancel
    }
}

/// The clock and the timer `DraftSync` runs on; `.live` is the wall clock and
/// `Task.sleep`, a test supplies its own.
public struct DraftSyncScheduling: Sendable {
    public let now: @MainActor @Sendable () -> Date
    public let schedule: @MainActor @Sendable (_ after: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) -> DraftSyncTimerHandle

    public init(
        now: @escaping @MainActor @Sendable () -> Date,
        schedule: @escaping @MainActor @Sendable (_ after: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) -> DraftSyncTimerHandle
    ) {
        (self.now, self.schedule) = (now, schedule)
    }

    public static let live = DraftSyncScheduling(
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
