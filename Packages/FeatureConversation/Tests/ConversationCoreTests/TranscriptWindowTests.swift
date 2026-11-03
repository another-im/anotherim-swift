import AnotherModels
import AnotherModelsFixtures
@testable import ConversationCore
import Foundation
import Testing

private let chat = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)
private let base: Int64 = 1_793_000_000_000_000

/// Messages 1…count, a minute apart, Alice's and ours in turn.
private func rows(_ range: ClosedRange<Int>) -> [MessageItem] {
    range.map { row($0) }
}

private func row(_ index: Int, mine: Bool? = nil) -> MessageItem {
    let isMine = mine ?? (index % 2 == 0)
    return MessageItem(
        key: base + Int64(index) * 60_000_000, ownID: isMine ? "own\(index)" : "",
        sender: isMine ? Fixtures.me : Fixtures.alice, body: "line \(index)", delivery: isMine ? .sent : nil
    )
}

private func key(_ index: Int) -> Int64 { base + Int64(index) * 60_000_000 }

/// A store of 200 rows, with switches to make a direction fail and a log of requests.
@MainActor
private final class Backend {
    var store = rows(1 ... 200)
    var failing = Set<HistoryDirection>()
    var asked: [HistoryDirection] = []
    var cancelled: [HistoryDirection] = []

    var client: ConversationClient {
        var client = ConversationClient.fixture(rows: store)
        client.history = { [unowned self] _, page, direction in
            asked.append(direction)
            if failing.contains(direction) { throw URLError(.notConnectedToInternet) }
            return switch page {
            case .latest: Array(store.suffix(50))
            case .before(let key): Array(store.filter { $0.key < key }.suffix(50))
            case .after(let key): Array(store.filter { $0.key > key }.prefix(50))
            }
        }
        client.jump = { [unowned self] _, target in
            guard case .key(let key) = target, let index = store.firstIndex(where: { $0.key == key }) else {
                return JumpResult(anchor: nil, messages: [])
            }
            let range = max(0, index - 25) ..< min(store.count, index + 25)
            return JumpResult(anchor: key, messages: Array(store[range]), reachesOldest: range.lowerBound == 0, reachesNewest: range.upperBound == store.count)
        }
        client.cancel = { [unowned self] _, direction in cancelled.append(direction) }
        return client
    }
}

@MainActor
struct TranscriptWindowTests {
    @Test func opensAtTheNewestPageAndPagesBackUntilDry() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        #expect(window.messages.map(\.key) == (151 ... 200).map(key))
        #expect(window.atTail)
        #expect(window.change == .reset)

        let first = window.messages[0].id
        await window.loadOlder()
        #expect(window.messages.count == 100)
        #expect(window.change == .prepended(firstBefore: first), "a page above says so, whatever the first row is")
        await window.loadOlder()
        await window.loadOlder()
        #expect(window.messages.count == 200)
        await window.loadOlder()
        #expect(window.olderExhausted)
        let asked = backend.asked.count
        await window.loadOlder()
        #expect(backend.asked.count == asked, "a dry archive is not asked again")
    }

    @Test func aFailedDirectionWaitsForRetryOrTheConnection() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        backend.failing = [.older]
        await window.loadOlder()
        #expect(window.loadError != nil)
        let asked = backend.asked.count
        await window.loadOlder()
        await window.loadOlder()
        #expect(backend.asked.count == asked, "a failed direction is quiet until retried")

        backend.failing = []
        await window.handle(.online(true))
        #expect(window.messages.count == 100)
        #expect(window.loadError == nil)
        #expect(window.messages.first?.key == key(101), "coming back online retries; it does not reload")
    }

    @Test func aPageAboveWaitsWhileTheTranscriptMoves() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        window.holdsOlder = true
        await window.loadOlder()
        #expect(window.messages.count == 50, "held while the fling runs")
        await window.loadOlder()
        #expect(backend.asked.filter { $0 == .older }.count == 1, "no second page while one waits")
        window.holdsOlder = false
        #expect(window.messages.count == 100)
        #expect(window.change == .prepended(firstBefore: row(151).id))
    }

    @Test func aCancelledRequestIsNotAFailure() async {
        let backend = Backend()
        var client = backend.client
        let history = client.history
        client.history = { chat, page, direction in
            if direction == .older { throw CancellationError() }
            return try await history(chat, page, direction)
        }
        let window = TranscriptWindow(chat: chat, client: client)
        await window.open()
        await window.loadOlder()
        #expect(window.loadError == nil)
        #expect(!window.isLoadingOlder)
    }

    @Test func liveRowsOnlyAtTheTailAndAJumpAwayFindsItsWayBack() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()

        await window.jump(to: .key(key(20)))
        #expect(window.highlight == key(20))
        #expect(window.jumpedTo?.key == key(20))
        #expect(!window.atTail)
        #expect(window.change == .reset)
        #expect(window.messages.first?.key == key(1))

        // Off the tail, a live row would leave a gap: it is not taken.
        backend.store.append(row(201))
        await window.handle(.new(row(201)))
        #expect(!window.messages.contains { $0.key == key(201) })

        // Paging forward reaches the tail the opening page saw, in a quiet chat too (no Tail event).
        backend.store.removeLast()
        while !window.atTail {
            await window.loadNewer()
        }
        #expect(window.messages.last?.key == key(200))
        await window.handle(.new(row(201)))
        #expect(window.messages.last?.key == key(201))
        #expect(window.change == .appended)
    }

    @Test func aJumpInsideTheWindowOnlyLightsTheRowAndAMissIsSaid() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        let asked = backend.asked.count
        await window.jump(to: .key(key(170)))
        #expect(window.highlight == key(170))
        #expect(backend.asked.count == asked)
        #expect(window.atTail)

        await window.jump(to: .key(42))
        #expect(window.jumpMissed)
    }

    @Test func aJumpCancelsWhatIsOutAndAFailedJumpIsRetried() async {
        let backend = Backend()
        var client = backend.client
        let failNext = Flag()
        let jump = client.jump
        client.jump = { chatID, target in
            if failNext.on {
                failNext.on = false
                throw URLError(.timedOut)
            }
            return try await jump(chatID, target)
        }
        let window = TranscriptWindow(chat: chat, client: client)
        await window.open()
        await window.jump(to: .key(key(10)))
        #expect(window.loadError != nil)
        #expect(window.atTail, "the window stays as it was")
        await window.retry()
        #expect(window.highlight == key(10))
        #expect(!window.atTail)
    }

    @Test func backToTheBottomKeepsTheRowsUntilTheNewestPageLands() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        await window.jump(to: .key(key(20)))
        #expect(!window.messages.isEmpty)
        await window.resetToBottom()
        #expect(window.atTail)
        #expect(window.messages.map(\.key) == (151 ... 200).map(key))
        #expect(backend.asked.last == .fresh)
    }

    @Test func aCatchUpThatStoredRowsReadsTheNewestPageAgainWithTheRowsShown() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        await window.handle(.catchUpStarted)
        // Our own send shows at once during the catch-up.
        backend.store.append(row(205, mine: true))
        await window.handle(.new(row(205, mine: true)))
        #expect(window.messages.last?.key == key(205))
        // The archive held replies older than it.
        backend.store.insert(contentsOf: rows(201 ... 204), at: 200)
        backend.store.sort { $0.key < $1.key }
        await window.handle(.catchUpDone(stored: 4, ofChat: true))
        #expect(window.messages.suffix(5).map(\.key) == (201 ... 205).map(key))
        #expect(backend.asked.last == .fresh)

        // The account's close after the chat's own asks nothing more.
        let asked = backend.asked.count
        await window.handle(.catchUpDone(stored: 9, ofChat: false))
        #expect(backend.asked.count == asked)
    }

    @Test func receiptsDuringACatchUpWaitForItsEnd() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        await window.handle(.catchUpStarted)
        await window.handle(.delivery(key(200), DeliveryChange(remote: "displayed")))
        #expect(window.messages.last?.delivery == .sent)
        await window.handle(.delivery(key(200), DeliveryChange(server: "failed", failReason: "gone")))
        #expect(window.messages.last?.delivery == .failed, "the server's word is shown at once")
        await window.handle(.delivery(key(200), DeliveryChange(server: "")))
        await window.handle(.catchUpDone(stored: 0, ofChat: true))
        #expect(window.messages.last?.delivery == .read)
    }

    @Test func anEncryptionFailureIsMarkedUntilTheServerSaysOtherwise() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        await window.handle(.delivery(key(200), DeliveryChange(server: "failed", failReason: "encrypt", encryptFailed: true)))
        #expect(window.messages.last?.encryptFailed == true)
        await window.handle(.delivery(key(200), DeliveryChange(remote: "received")))
        #expect(window.messages.last?.encryptFailed == true, "a receipt says nothing of the failure")
        await window.handle(.delivery(key(200), DeliveryChange(server: "pending")))
        #expect(window.messages.last?.encryptFailed == false)
    }

    @Test func editsOutsideTheWindowAreNotInsertedAndAConfirmationReKeys() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        var old = row(3)
        old.body = "changed"
        await window.handle(.edited(old))
        #expect(!window.messages.contains { $0.key == key(3) })

        var shown = row(199)
        shown.body = "changed"
        await window.handle(.edited(shown))
        #expect(window.messages.first { $0.key == key(199) }?.body == "changed")

        let id = window.messages.last?.id
        await window.handle(.confirmed(key(200), newKey: key(198) + 1, DeliveryChange(server: "")))
        #expect(window.messages.map(\.key) == window.messages.map(\.key).sorted())
        #expect(window.messages.first { $0.id == id }?.key == key(198) + 1, "the row keeps its id under its new stamp")

        await window.handle(.retracted(key(199)))
        #expect(window.messages.first { $0.key == key(199) }?.kind == .retracted)
        await window.handle(.removed(key(197)))
        #expect(!window.messages.contains { $0.key == key(197) })
    }

    @Test func anUnreadableRunAboveTheWindowIsLeftOut() async {
        let backend = Backend()
        let window = TranscriptWindow(chat: chat, client: backend.client)
        await window.open()
        let run = MessageItem(key: key(100), sender: Fixtures.alice, kind: .unreadable(count: 3))
        await window.handle(.new(run))
        #expect(!window.messages.contains { $0.key == key(100) })
        let inside = MessageItem(key: key(170) + 1, sender: Fixtures.alice, kind: .unreadable(count: 2))
        await window.handle(.new(inside))
        #expect(window.messages.contains { $0.key == key(170) + 1 })
    }
}

@MainActor
private final class Flag {
    var on = true
}

@MainActor
struct DeliveryChangeTests {
    @Test func receiptsMoveForwardAndTheServerDecides() {
        #expect(DeliveryChange(remote: "delivered").applied(to: .read) == .read)
        #expect(DeliveryChange(remote: "displayed").applied(to: .sent) == .read)
        #expect(DeliveryChange(remote: "read").applied(to: .failed) == .failed)
        #expect(DeliveryChange(server: "pending").applied(to: .failed) == .sending, "a retry goes again")
        #expect(DeliveryChange(server: "failed").applied(to: .read) == .failed)
    }
}
