import Foundation
import XCTest
@testable import AnotherIM

/// The draft rule (NOTIFY.md §3), the twin of the drafts tests in
/// anotherim-web's `test/quiet.test.ts` and of `state/draft-sync.ts`.
///
/// The class under test is `AnotherIM/Screens/Chat/DraftSync.swift`; the
/// tests drive it through `DraftSyncHarness` below, a thin facade that
/// speaks in `BareJID`s, reports an applied draft through `onApply`, and
/// hands the fake clock in as a `DraftSyncScheduling`. a draft goes out to
/// the sync store (`sync set`/`delete` of `draft/<chat>`) through the backend actor, so every publish is awaited with
/// `waitUntil` rather than read synchronously after the call; the timer and
/// the clock are faked (`FakeDraftClock`), so no test waits three seconds.
@MainActor
final class DraftSyncTests: XCTestCase {
    private let acc = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let reed = try! BareJID("reed@example.org") // swiftlint:disable:this force_try
    private let mole = try! BareJID("mole@example.org") // swiftlint:disable:this force_try

    /// `DRAFT_SYNC_MS` in seconds.
    private var delay: TimeInterval {
        TimeInterval(DraftSync.DRAFT_SYNC_MS) / 1000
    }

    // swiftlint:disable:next large_tuple
    private func makeSync() async throws -> (sync: DraftSyncHarness, clock: FakeDraftClock, transport: FakeTransport, applied: AppliedDrafts) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(store: FakeSyncStore())
        let api = TackyAPI(backend: backend)
        let clock = FakeDraftClock()
        let applied = AppliedDrafts()
        let sync = DraftSyncHarness(api: api, clock: clock)
        sync.onApply = { _, chat, text in applied.record(chat: chat, text: text) }
        return (sync, clock, transport, applied)
    }

    /// The draft writes sent, read back as 1.2's `chats draft {acc, jid,
    /// text}` (a delete is the empty text): `sync set` / `sync delete` of
    /// `draft/<chat>` since libtacky 1.3.
    private nonisolated func draftWrites(_ transport: FakeTransport) -> [FakeTransport.SentFrame] {
        transport.sent.compactMap { frame in
            guard frame.module == "sync", frame.method == "set" || frame.method == "delete" else { return nil }
            let key = frame.args["key"].stringValue
            guard key.hasPrefix("draft/") else { return nil }
            let text = frame.method == "set" ? TackyAPI.draftText(frame.args["value"].stringValue) : ""
            let args: JSONValue = ["acc": frame.args["acc"], "jid": .string(String(key.dropFirst(6))), "text": .string(text)]
            return FakeTransport.SentFrame(module: "chats", method: "draft", args: args, token: frame.token, raw: frame.raw)
        }
    }

    private func draftArgs(_ chat: BareJID, _ text: String) -> JSONValue {
        ["acc": .string(acc.rawValue), "jid": .string(chat.rawValue), "text": .string(text)]
    }

    // MARK: - Publishing

    func testALocalEditPublishesOnceAfterTheDelayNotBefore() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "hel")
        sync.localEdit(account: acc, chat: reed, text: "hello")

        clock.advance(by: delay - 0.05)
        await settle()
        XCTAssertTrue(draftWrites(transport).isEmpty)

        clock.advance(by: 0.1)
        await waitUntil { draftWrites(transport).count == 1 }
        let frame = try XCTUnwrap(draftWrites(transport).last)
        XCTAssertEqual(frame.args, draftArgs(reed, "hello"))
        XCTAssertEqual(sync.published(account: acc, chat: reed), "hello")

        // Nothing more without another keystroke.
        clock.advance(by: delay * 2)
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 1)
    }

    func testASecondEditInsideTheDelayReArmsTheTimer() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "one")
        clock.advance(by: delay - 1)
        sync.localEdit(account: acc, chat: reed, text: "one two")

        // Past the first edit's deadline, not yet the second's.
        clock.advance(by: 1.5)
        await settle()
        XCTAssertTrue(draftWrites(transport).isEmpty)

        clock.advance(by: delay - 1.5 + 0.05)
        await waitUntil { draftWrites(transport).count == 1 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(reed, "one two"))
    }

    func testTheSameTextIsNotPublishedTwice() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        await waitUntil { draftWrites(transport).count == 1 }

        sync.localEdit(account: acc, chat: reed, text: "hello ")
        sync.localEdit(account: acc, chat: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 1)

        // Nor does a flush of unchanged words.
        sync.flush(account: acc, chat: reed)
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 1)
    }

    func testAnEmptiedFieldPublishesTheRetraction() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        await waitUntil { draftWrites(transport).count == 1 }

        sync.localEdit(account: acc, chat: reed, text: "")
        clock.advance(by: delay + 0.05)
        await waitUntil { draftWrites(transport).count == 2 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(reed, ""))
        XCTAssertEqual(sync.published(account: acc, chat: reed), "")
    }

    func testAnEmptyFieldThatWasNeverPublishedPublishesNothing() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "x")
        sync.localEdit(account: acc, chat: reed, text: "")
        clock.advance(by: delay + 0.05)
        await settle()
        XCTAssertTrue(draftWrites(transport).isEmpty)
    }

    func testChatsAreArmedIndependently() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "to reed")
        clock.advance(by: 1)
        sync.localEdit(account: acc, chat: mole, text: "to mole")

        clock.advance(by: delay - 1 + 0.05)
        await waitUntil { draftWrites(transport).count == 1 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(reed, "to reed"))

        clock.advance(by: 1)
        await waitUntil { draftWrites(transport).count == 2 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(mole, "to mole"))
    }

    // MARK: - Sending and flushing

    func testSentResetsSoTheNextEditPublishesAgain() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        await waitUntil { draftWrites(transport).count == 1 }

        // A send: Tacky retracts the draft itself; only the memory resets, no publish.
        sync.sent(account: acc, chat: reed)
        XCTAssertEqual(sync.published(account: acc, chat: reed), "")
        clock.advance(by: delay + 0.05)
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 1)

        // The same words typed again are new to the other devices.
        sync.localEdit(account: acc, chat: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        await waitUntil { draftWrites(transport).count == 2 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(reed, "hello"))
    }

    func testSentCancelsAPendingPublish() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "sent now")
        sync.sent(account: acc, chat: reed)
        clock.advance(by: delay + 0.05)
        await settle()
        XCTAssertTrue(draftWrites(transport).isEmpty)
        XCTAssertEqual(sync.published(account: acc, chat: reed), "")
    }

    func testFlushPublishesAtOnceAndDisarmsTheTimer() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "soon")
        sync.flush(account: acc, chat: reed)
        await waitUntil { draftWrites(transport).count == 1 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(reed, "soon"))
        XCTAssertEqual(sync.published(account: acc, chat: reed), "soon")

        clock.advance(by: delay + 0.05)
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 1)
    }

    func testFlushAllPublishesEveryArmedChatAtOnce() async throws {
        let (sync, clock, transport, _) = try await makeSync()
        sync.localEdit(account: acc, chat: reed, text: "to reed")
        sync.localEdit(account: acc, chat: mole, text: "to mole")
        sync.flushAll()
        await waitUntil { draftWrites(transport).count == 2 }
        let texts = draftWrites(transport).map { $0.args["jid"].stringValue + ":" + $0.args["text"].stringValue }
        XCTAssertEqual(Set(texts), ["reed@example.org:to reed", "mole@example.org:to mole"])
        XCTAssertEqual(sync.published(account: acc, chat: reed), "to reed")
        XCTAssertEqual(sync.published(account: acc, chat: mole), "to mole")

        // Nothing armed any more, and nothing to say.
        clock.advance(by: delay + 0.05)
        await settle()
        sync.flushAll()
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 2)
    }

    // MARK: - Incoming drafts

    func testAnIncomingDraftWithANewerStampAppliesWhenTheChatIsNotOpen() async throws {
        let (sync, clock, transport, applied) = try await makeSync()
        let wasApplied = sync.incoming(account: acc, chat: mole, text: "from the phone", stamp: rfc3339(clock.date), isChatOpen: false)
        XCTAssertTrue(wasApplied)
        XCTAssertEqual(applied.texts, ["from the phone"])
        XCTAssertEqual(applied.chats, [mole])
        XCTAssertEqual(sync.published(account: acc, chat: mole), "from the phone")

        // What another device published is not published back.
        clock.advance(by: delay + 0.05)
        await settle()
        XCTAssertTrue(draftWrites(transport).isEmpty)
    }

    func testAnIncomingDraftAppliesToAnOpenChatThatIsQuiet() async throws {
        let (sync, clock, transport, applied) = try await makeSync()
        let edited = clock.date
        sync.localEdit(account: acc, chat: reed, text: "mine")
        clock.advance(by: delay + 1)
        await waitUntil { draftWrites(transport).count == 1 }

        let wasApplied = sync.incoming(account: acc, chat: reed, text: "theirs", stamp: rfc3339(edited.addingTimeInterval(5)), isChatOpen: true)
        XCTAssertTrue(wasApplied)
        XCTAssertEqual(applied.texts, ["theirs"])
        XCTAssertEqual(sync.published(account: acc, chat: reed), "theirs")
    }

    func testAnIncomingDraftYoungerThanTheDelayAfterALocalEditInTheOpenChatIsNotApplied() async throws {
        let (sync, clock, transport, applied) = try await makeSync()
        let edited = clock.date
        sync.localEdit(account: acc, chat: reed, text: "typing here")
        clock.advance(by: 1)

        let wasApplied = sync.incoming(account: acc, chat: reed, text: "older elsewhere", stamp: rfc3339(edited.addingTimeInterval(1)), isChatOpen: true)
        XCTAssertFalse(wasApplied)
        XCTAssertTrue(applied.texts.isEmpty)

        // The local words win and go out on the next quiet moment.
        clock.advance(by: delay)
        await waitUntil { draftWrites(transport).count == 1 }
        XCTAssertEqual(draftWrites(transport).last?.args, draftArgs(reed, "typing here"))
        XCTAssertEqual(sync.published(account: acc, chat: reed), "typing here")
    }

    func testAnIncomingStampNotNewerThanTheLastLocalEditIsIgnored() async throws {
        let (sync, clock, transport, applied) = try await makeSync()
        clock.advance(by: 10)
        let edited = clock.date
        sync.localEdit(account: acc, chat: reed, text: "mine")
        clock.advance(by: delay + 1)
        await waitUntil { draftWrites(transport).count == 1 }

        XCTAssertFalse(sync.incoming(account: acc, chat: reed, text: "same instant", stamp: rfc3339(edited), isChatOpen: false))
        XCTAssertFalse(sync.incoming(account: acc, chat: reed, text: "earlier", stamp: rfc3339(edited.addingTimeInterval(-5)), isChatOpen: false))
        XCTAssertTrue(applied.texts.isEmpty)
        XCTAssertEqual(sync.published(account: acc, chat: reed), "mine")

        XCTAssertTrue(sync.incoming(account: acc, chat: reed, text: "later", stamp: rfc3339(edited.addingTimeInterval(5)), isChatOpen: false))
        XCTAssertEqual(applied.texts, ["later"])
    }

    func testAnIncomingDraftWithNoLocalEditYetAppliesWhateverItsStamp() async throws {
        let (sync, _, _, applied) = try await makeSync()
        XCTAssertTrue(sync.incoming(account: acc, chat: reed, text: "old but new here", stamp: "2000-01-01T00:00:00Z", isChatOpen: false))
        XCTAssertTrue(sync.incoming(account: acc, chat: mole, text: "no stamp at all", stamp: "", isChatOpen: false))
        XCTAssertEqual(applied.texts, ["old but new here", "no stamp at all"])
    }

    func testARetractionFromAnotherDeviceClearsTheDraftHere() async throws {
        // A draft heard from the phone, applied, then shown and reported
        // back by the composer as an edit here; the phone then sends, and
        // libtacky tells the retraction with no stamp (`ts 0`).
        let (sync, clock, _, _) = try await makeSync()
        let micros = String(Int64(clock.date.timeIntervalSince1970 * 1_000_000))
        XCTAssertTrue(sync.incoming(account: acc, chat: reed, text: "from the phone", stamp: micros, isChatOpen: false))
        sync.localEdit(account: acc, chat: reed, text: "from the phone")
        clock.advance(by: delay + 1)
        XCTAssertTrue(sync.incoming(account: acc, chat: reed, text: "", stamp: "0", isChatOpen: true))
        XCTAssertEqual(sync.sync.text(acc: acc.rawValue, jid: reed.rawValue), "")
    }

    func testStampsReadInMicrosecondsAndAStaleOneIsDropped() async throws {
        let now = Date(timeIntervalSince1970: 1_794_333_550)
        XCTAssertEqual(try XCTUnwrap(DraftSync.date(fromStamp: "1794333550878502")).timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(DraftSync.date(fromStamp: "1794333550878")).timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(DraftSync.date(fromStamp: "1794333550")).timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1)
        XCTAssertNil(DraftSync.date(fromStamp: "0"))

        let (sync, _, _, _) = try await makeSync()
        XCTAssertTrue(sync.incoming(account: acc, chat: reed, text: "newer", stamp: "1794333560000000", isChatOpen: false))
        XCTAssertFalse(sync.incoming(account: acc, chat: reed, text: "older", stamp: "1794333550000000", isChatOpen: false))
        XCTAssertEqual(sync.sync.text(acc: acc.rawValue, jid: reed.rawValue), "newer")
    }

    func testAnAppliedDraftDisarmsAPendingLocalPublish() async throws {
        let (sync, clock, transport, applied) = try await makeSync()
        let edited = clock.date
        sync.localEdit(account: acc, chat: reed, text: "mine")
        clock.advance(by: delay + 0.5)
        await waitUntil { draftWrites(transport).count == 1 }

        // Typed, then the chat is left; before the timer fires, another
        // device's later words arrive: they replace ours, and ours never go out.
        sync.localEdit(account: acc, chat: reed, text: "mine more")
        XCTAssertTrue(sync.incoming(account: acc, chat: reed, text: "theirs", stamp: rfc3339(edited.addingTimeInterval(60)), isChatOpen: false))
        XCTAssertEqual(applied.texts, ["theirs"])
        clock.advance(by: delay + 0.5)
        await settle()
        XCTAssertEqual(draftWrites(transport).count, 1)
        XCTAssertEqual(sync.published(account: acc, chat: reed), "theirs")
    }

    // MARK: - The chat list's row

    /// anotherim-js state/drafts.ts `draftShown`: not over a newer message, nor over an unread one.
    func testTheRowShowsItsDraftOnlyOverAnOlderReadMessage() {
        let typed = Date(timeIntervalSince1970: 1_780_000_000)
        let micros = Int64(typed.timeIntervalSince1970 * 1_000_000)
        XCTAssertTrue(ChatListRow.showsDraft("words", at: typed, lastMessage: micros - 1, unread: 0))
        XCTAssertTrue(ChatListRow.showsDraft("words", at: nil, lastMessage: 0, unread: 0), "no message at all")
        XCTAssertFalse(ChatListRow.showsDraft("words", at: typed, lastMessage: micros + 1_000_000, unread: 0), "a message came after it")
        XCTAssertFalse(ChatListRow.showsDraft("words", at: typed, lastMessage: micros - 1, unread: 1), "an unread message is the news")
        XCTAssertFalse(ChatListRow.showsDraft("words", at: nil, lastMessage: micros, unread: 0), "a draft with no stamp is the older")
        XCTAssertFalse(ChatListRow.showsDraft("  \n", at: typed, lastMessage: 0, unread: 0))
    }
}

// MARK: - The fakes

/// A one-shot timer the fake clock hands out and `DraftSync` can disarm.
@MainActor
private protocol DraftSyncTimerToken: AnyObject {
    func cancel()
}

/// `DraftSync` in the vocabulary of these tests: `BareJID`s, an `onApply`
/// callback for a draft the rule took from another device, and the open
/// chat answered per call (`isChatOpen`) rather than kept in the class.
@MainActor
private final class DraftSyncHarness {
    let sync: DraftSync
    var onApply: ((BareJID, BareJID, String) -> Void)?

    init(api: TackyAPI, clock: FakeDraftClock) {
        let scheduling = DraftSyncScheduling(
            now: { clock.date },
            schedule: { seconds, body in
                let token = clock.schedule(seconds, body)
                return DraftSyncTimerHandle(cancel: { token.cancel() })
            }
        )
        sync = DraftSync(
            publish: { acc, jid, text in await api.chatDraft(acc, jid: jid, text: text) },
            scheduling: scheduling
        )
    }

    func localEdit(account: BareJID, chat: BareJID, text: String) {
        sync.onText(acc: account.rawValue, jid: chat.rawValue, text: text)
    }

    func sent(account: BareJID, chat: BareJID) {
        sync.onSent(acc: account.rawValue, jid: chat.rawValue)
    }

    func flush(account: BareJID, chat: BareJID) {
        sync.flush(acc: account.rawValue, jid: chat.rawValue)
    }

    func flushAll() {
        sync.flushAll()
    }

    @discardableResult
    func incoming(account: BareJID, chat: BareJID, text: String, stamp: String, isChatOpen: Bool) -> Bool {
        guard let applied = sync.incoming(acc: account.rawValue, jid: chat.rawValue, text: text, stamp: stamp, isOpen: isChatOpen) else {
            return false
        }
        onApply?(account, chat, applied)
        return true
    }

    func published(account: BareJID, chat: BareJID) -> String {
        sync.published(acc: account.rawValue, jid: chat.rawValue)
    }
}

/// What `onApply` was called with, in order.
@MainActor
private final class AppliedDrafts {
    private(set) var chats: [BareJID] = []
    private(set) var texts: [String] = []

    func record(chat: BareJID, text: String) {
        chats.append(chat)
        texts.append(text)
    }
}

/// A one-shot timer the fake clock fires. Its isolation follows the
/// protocol's (a `@MainActor` protocol makes it `@MainActor`); it is only
/// ever touched from the main actor either way.
private final class FakeDraftTimer: DraftSyncTimerToken {
    let fireAt: TimeInterval
    let action: @MainActor () -> Void
    private(set) var cancelled = false

    init(fireAt: TimeInterval, action: @escaping @MainActor () -> Void) {
        self.fireAt = fireAt
        self.action = action
    }

    func cancel() {
        cancelled = true
    }
}

/// A clock that moves only when told, firing the timers it passes in order.
@MainActor
private final class FakeDraftClock {
    /// Seconds since the epoch; a whole number, so RFC 3339 stamps of it are exact.
    private(set) var now: TimeInterval
    private var timers: [FakeDraftTimer] = []

    init(start: TimeInterval = 1_790_000_000) {
        now = start
    }

    var date: Date {
        Date(timeIntervalSince1970: now)
    }

    func schedule(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any DraftSyncTimerToken {
        let timer = FakeDraftTimer(fireAt: now + seconds, action: action)
        timers.append(timer)
        return timer
    }

    /// Move forward, firing every live timer due on the way, earliest first;
    /// a timer armed by a firing one is considered in the same pass.
    func advance(by seconds: TimeInterval) {
        let target = now + seconds
        while true {
            timers.removeAll { $0.cancelled }
            guard let next = timers.min(by: { $0.fireAt < $1.fireAt }), next.fireAt <= target else { break }
            now = max(now, next.fireAt)
            timers.removeAll { $0 === next }
            next.action()
        }
        now = target
    }
}
