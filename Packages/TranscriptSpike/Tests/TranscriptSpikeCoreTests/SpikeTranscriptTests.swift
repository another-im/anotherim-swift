import Testing
@testable import TranscriptSpikeCore

@MainActor
struct SpikeTranscriptTests {
    @Test func startsWithTheNewestPage() {
        let t = SpikeTranscript(total: 1000, page: 100)
        #expect(t.messages.map(\.id) == Array(900..<1000))
        #expect(t.hasOlder)
    }

    @Test func olderPagesPrependInOrderUntilTheFirst() {
        let t = SpikeTranscript(total: 250, page: 100)
        #expect(t.loadOlder() == 100)
        #expect(t.loadOlder() == 50)
        #expect(t.loadOlder() == 0)
        #expect(t.messages.map(\.id) == Array(0..<250))
        #expect(!t.hasOlder)
    }

    @Test func receiveAppendsTheNextId() {
        let t = SpikeTranscript(total: 10, page: 5)
        t.receive()
        #expect(t.messages.last?.id == 10)
        #expect(t.total == 11)
    }

    @Test func jumpLoadsAWindowAroundTheId() {
        let t = SpikeTranscript(total: 10_000, page: 200)
        t.load(around: 42)
        #expect(t.messages.first?.id == 0)
        #expect(t.messages.contains { $0.id == 42 })
        t.load(around: 5000)
        #expect(t.messages.map(\.id) == Array(4900..<5100))
    }

    @Test func afterAJumpNewerPagesAppendUpToTheNewest() {
        let t = SpikeTranscript(total: 1000, page: 100)
        t.load(around: 850)
        #expect(t.hasNewer)
        #expect(t.loadNewer() == 100)
        #expect(t.loadNewer() == 0)
        #expect(t.messages.last?.id == 999)
        #expect(!t.hasNewer)
    }

    @Test func messagesAreStable() {
        #expect(SpikeMessage.make(7) == SpikeMessage.make(7))
        #expect(SpikeMessage.make(7).text.hasPrefix("#7 "))
        // Some pictures and some runs among the first thousand.
        let some = (0..<1000).map(SpikeMessage.make)
        #expect(some.contains { $0.pictureAspect != nil })
        #expect(some.contains { !$0.startsRun })
    }
}
