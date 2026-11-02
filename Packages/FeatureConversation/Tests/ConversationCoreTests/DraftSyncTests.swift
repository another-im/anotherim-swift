@testable import ConversationCore
import Foundation
import Testing

/// The draft rule (NOTIFY.md §3), the twin of anotherim-js's
/// `state/draft-sync.ts` tests, moved here with `DraftSync` from the app's
/// tests: the clock and the timers are fakes, the publishes are recorded.
@MainActor
struct DraftSyncTests {
    private let acc = "ann@example.org"
    private let reed = "reed@example.org"
    private let mole = "mole@example.org"
    private let delay = TimeInterval(DraftSync.DRAFT_SYNC_MS) / 1000

    private func make() -> (DraftSync, FakeClock, Published) {
        let clock = FakeClock()
        let published = Published()
        let sync = DraftSync(
            publish: { _, jid, text in published.record(jid, text) },
            scheduling: DraftSyncScheduling(
                now: { clock.date },
                schedule: { seconds, body in
                    let timer = clock.schedule(seconds, body)
                    return DraftSyncTimerHandle(cancel: { timer.cancelled = true })
                }
            )
        )
        return (sync, clock, published)
    }

    @Test func aLocalEditPublishesOnceAfterTheDelayNotBefore() async {
        let (sync, clock, published) = make()
        sync.onText(acc: acc, jid: reed, text: "hel")
        sync.onText(acc: acc, jid: reed, text: "hello")
        clock.advance(by: delay - 0.05)
        await settle()
        #expect(published.calls.isEmpty)
        clock.advance(by: 0.1)
        await settle()
        #expect(published.calls == ["\(reed):hello"])
        clock.advance(by: delay * 2)
        await settle()
        #expect(published.calls.count == 1)
    }

    @Test func aSecondEditInsideTheDelayReArmsTheTimer() async {
        let (sync, clock, published) = make()
        sync.onText(acc: acc, jid: reed, text: "one")
        clock.advance(by: delay - 1)
        sync.onText(acc: acc, jid: reed, text: "one two")
        clock.advance(by: 1.5)
        await settle()
        #expect(published.calls.isEmpty)
        clock.advance(by: delay)
        await settle()
        #expect(published.calls == ["\(reed):one two"])
    }

    @Test func theSameTextIsNotPublishedTwiceAndAnEmptiedFieldRetracts() async {
        let (sync, clock, published) = make()
        sync.onText(acc: acc, jid: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        sync.onText(acc: acc, jid: reed, text: "hello ")
        sync.onText(acc: acc, jid: reed, text: "hello")
        clock.advance(by: delay + 0.05)
        sync.flush(acc: acc, jid: reed)
        await settle()
        #expect(published.calls == ["\(reed):hello"])

        sync.onText(acc: acc, jid: reed, text: "")
        clock.advance(by: delay + 0.05)
        await settle()
        #expect(published.calls == ["\(reed):hello", "\(reed):"])
    }

    @Test func anEmptyFieldNeverPublishedPublishesNothing() async {
        let (sync, clock, published) = make()
        sync.onText(acc: acc, jid: reed, text: "x")
        sync.onText(acc: acc, jid: reed, text: "")
        clock.advance(by: delay + 0.05)
        await settle()
        #expect(published.calls.isEmpty)
    }

    @Test func aSendResetsAndCancelsAPendingPublish() async {
        let (sync, clock, published) = make()
        sync.onText(acc: acc, jid: reed, text: "sent now")
        sync.onSent(acc: acc, jid: reed)
        clock.advance(by: delay + 0.05)
        await settle()
        #expect(published.calls.isEmpty)

        sync.onText(acc: acc, jid: reed, text: "sent now")
        clock.advance(by: delay + 0.05)
        await settle()
        #expect(published.calls == ["\(reed):sent now"], "the same words typed again are new")
    }

    @Test func flushAllPublishesEveryArmedChat() async {
        let (sync, _, published) = make()
        sync.onText(acc: acc, jid: reed, text: "to reed")
        sync.onText(acc: acc, jid: mole, text: "to mole")
        sync.flushAll()
        await settle()
        #expect(Set(published.calls) == ["\(reed):to reed", "\(mole):to mole"])
        sync.flushAll()
        await settle()
        #expect(published.calls.count == 2)
    }

    @Test func leavingTheOpenChatFlushesIt() async {
        let (sync, _, published) = make()
        sync.setOpenChat(acc: acc, jid: reed)
        sync.onText(acc: acc, jid: reed, text: "bye")
        sync.setOpenChat(acc: nil, jid: nil)
        await settle()
        #expect(published.calls == ["\(reed):bye"])
    }

    @Test func incomingDraftsFollowTheRule() async {
        let (sync, clock, published) = make()
        #expect(sync.incoming(acc: acc, jid: mole, text: "from the phone", stamp: stamp(clock.date), isOpen: false) == "from the phone")
        #expect(sync.published(acc: acc, jid: mole) == "from the phone")

        // A local edit in the open chat younger than the delay wins.
        let edited = clock.date
        sync.onText(acc: acc, jid: reed, text: "typing here")
        clock.advance(by: 1)
        #expect(sync.incoming(acc: acc, jid: reed, text: "elsewhere", stamp: stamp(edited.addingTimeInterval(1)), isOpen: true) == nil)
        clock.advance(by: delay)
        await settle()
        #expect(published.calls == ["\(reed):typing here"])

        // A stamp not newer than the last local edit is ignored; a later one applies.
        #expect(sync.incoming(acc: acc, jid: reed, text: "earlier", stamp: stamp(edited.addingTimeInterval(-5)), isOpen: false) == nil)
        #expect(sync.incoming(acc: acc, jid: reed, text: "later", stamp: stamp(edited.addingTimeInterval(60)), isOpen: false) == "later")
        #expect(sync.incoming(acc: acc, jid: "x@example.org", text: "no stamp", stamp: "", isOpen: false) == "no stamp")
    }

    @Test func stampsReadAsRFC3339OrEpochSecondsOrMilliseconds() {
        #expect(DraftSync.date(fromStamp: "2000-01-01T00:00:00Z") == Date(timeIntervalSince1970: 946_684_800))
        #expect(DraftSync.date(fromStamp: "2000-01-01T00:00:00.500Z")?.timeIntervalSince1970 == 946_684_800.5)
        #expect(DraftSync.date(fromStamp: "1700000000") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(DraftSync.date(fromStamp: "1700000000000") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(DraftSync.date(fromStamp: "") == nil)
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private func settle() async {
        for _ in 0 ..< 5 { await Task.yield() }
    }
}

@MainActor
private final class Published {
    private(set) var calls: [String] = []
    func record(_ jid: String, _ text: String) { calls.append("\(jid):\(text)") }
}

@MainActor
private final class FakeTimer {
    let fireAt: TimeInterval
    let action: @MainActor @Sendable () -> Void
    var cancelled = false

    init(fireAt: TimeInterval, action: @escaping @MainActor @Sendable () -> Void) {
        (self.fireAt, self.action) = (fireAt, action)
    }
}

/// A clock that moves only when told, firing the timers it passes in order.
@MainActor
private final class FakeClock {
    private(set) var now: TimeInterval = 1_790_000_000
    private var timers: [FakeTimer] = []

    var date: Date { Date(timeIntervalSince1970: now) }

    func schedule(_ seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> FakeTimer {
        let timer = FakeTimer(fireAt: now + seconds, action: action)
        timers.append(timer)
        return timer
    }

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
