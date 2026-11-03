import AnotherModels
import AnotherModelsFixtures
@testable import CallsCore
import Foundation
import Testing

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
    return calendar
}()

private func call(_ minutesAgo: Double, _ outcome: CallLog.Outcome, outgoing: Bool = false, peer: String = Fixtures.alice.jid) -> CallItem {
    CallItem(
        id: "\(peer) \(minutesAgo)", peer: ChatID(account: Fixtures.account, jid: peer), name: peer,
        date: Fixtures.now.addingTimeInterval(-minutesAgo * 60), log: CallLog(outcome: outcome, outgoing: outgoing)
    )
}

@MainActor
struct CallsLogModelTests {
    func model(_ log: [CallItem] = Fixtures.calls) async -> CallsLogModel {
        let model = CallsLogModel(client: .fixture(log: log))
        model.calendar = utc
        await model.reload()
        return model
    }

    @Test func daysNewestFirstEachNewestFirst() async {
        // Now is 12:00 UTC: 10 minutes and 11 hours ago are today, 13 hours ago yesterday.
        let model = await model([call(13 * 60, .ended), call(10, .missed), call(11 * 60, .declined)])
        #expect(model.days.map(\.items.count) == [2, 1])
        #expect(model.days[0].items.map(\.log.outcome) == [.missed, .declined])
        #expect(model.days[0].day == utc.startOfDay(for: Fixtures.now))
    }

    @Test func missedKeepsWhatRangHereUnanswered() async {
        let model = await model([
            call(1, .missed), call(2, .unanswered), call(3, .unanswered, outgoing: true), call(4, .failed), call(5, .declined)
        ])
        model.filter = .missed
        #expect(model.days.flatMap(\.items).map(\.id) == [call(1, .missed).id, call(2, .unanswered).id])
        model.filter = .all
        #expect(model.days.flatMap(\.items).count == 5)
    }

    @Test func pagesUntilAnEmptyOne() async {
        let model = await model()
        #expect(model.items.count == 5)
        #expect(model.hasMore)
        await model.loadMore()
        await model.loadMore()
        #expect(model.items.count == Fixtures.calls.count)
        await model.loadMore()
        #expect(!model.hasMore)
        #expect(model.items.map(\.key) == model.items.map(\.key).sorted(by: >))
    }

    @Test func aReloadKeepsThePagesShown() async {
        let model = await model()
        await model.loadMore()
        #expect(model.items.count == 10)
        await model.reload()
        #expect(model.items.count == 10)
    }

    @Test func missedReadsOnUntilAScreenfulShows() async {
        // Pages of five; thirty missed calls among answered ones, one in three.
        let log = (1...90).map { call(Double($0), $0 % 3 == 0 ? .missed : .ended) }
        let model = await model(log)
        model.filter = .missed
        #expect(model.days.flatMap(\.items).count == 1)
        await model.fill()
        #expect(model.days.flatMap(\.items).count == CallsLogModel.screenful)
        #expect(model.lastShown?.log.outcome == .missed)
        await model.loadMore()
        #expect(model.days.flatMap(\.items).count == CallsLogModel.screenful + 1)
        #expect(model.hasMore)
        await model.fill()
        #expect(model.days.flatMap(\.items).count == CallsLogModel.screenful + 1, "enough shown: nothing more read")
    }

    @Test func missedReadsAFewToTheEnd() async {
        let model = await model((1...12).map { call(Double($0), $0 == 11 ? .missed : .ended) })
        model.filter = .missed
        #expect(model.days.isEmpty)
        await model.fill()
        #expect(model.days.flatMap(\.items).map(\.id) == [call(11, .missed).id])
        #expect(!model.hasMore)
    }

    @Test func noCallBackDuringACall() async {
        let model = CallsLogModel(client: .fixture(Fixtures.callsState("audio")))
        #expect(model.isCallLive)
        let call = model.client.state().call
        model.callBack(Fixtures.calls[0])
        #expect(model.client.state().call == call)
        #expect(!CallsLogModel(client: .fixture(Fixtures.callsState("ended"))).isCallLive)
    }

    @Test func deleteGoesAtOnceAndARefusalBringsItBack() async {
        let refused = call(1, .missed, peer: "x@example.invalid")
        let model = await model([refused, call(2, .ended)])
        await model.delete(call(2, .ended))
        #expect(model.items.map(\.id) == [refused.id])
        await model.delete(refused)
        #expect(model.items.map(\.id) == [refused.id])
        #expect(model.error == "The server did not answer.")
    }

    @Test func callBackPlacesTheSameMedia() async throws {
        let client = CallsClient.fixture()
        let model = CallsLogModel(client: client)
        let video = try #require(Fixtures.calls.first { $0.log.video })
        model.callBack(video)
        #expect(client.state().call?.peer == video.peer)
        #expect(client.state().call?.video == true)
        #expect(client.state().call?.phase == .calling)
    }
}

@MainActor
struct CallModelTests {
    @Test func statusFollowsThePhase() throws {
        let audio = try #require(Fixtures.callsState("audio").call)
        #expect(CallModel.status(of: audio) == .connected(since: audio.connectedAt))
        #expect(CallModel.status(of: try #require(Fixtures.callsState("incoming").call)) == .incoming(video: true))
        #expect(CallModel.status(of: try #require(Fixtures.callsState("ended").call)) == .over(.noAnswer))
    }

    @Test func finishWords() throws {
        var call = try #require(Fixtures.callsState("audio").call)
        call.phase = .failed
        call.reason = "No media path to the peer"
        #expect(CallModel.finish(of: call) == .connectivity)
        call.reason = "negotiation"
        #expect(CallModel.finish(of: call) == .failed)
        call.phase = .ended
        for (outcome, finish) in [(CallLog.Outcome.ended, CallModel.Finish.ended), (.declined, .declined), (.missed, .missed), (.otherDevice, .answeredElsewhere)] {
            call.outcome = outcome
            #expect(CallModel.finish(of: call) == finish)
        }
    }

    @Test func onlyAnOutgoingCallThatDidNotGetThroughIsPlacedAgain() throws {
        var call = try #require(Fixtures.callsState("ended").call)
        #expect(CallModel.canCallAgain(call))
        call.outcome = .ended
        #expect(!CallModel.canCallAgain(call))
        call.outcome = .declined
        call.outgoing = false
        #expect(!CallModel.canCallAgain(call))
    }

    @Test func actionsReachTheCallAndANewCallUnfolds() async {
        let model = CallModel(client: .fixture(Fixtures.callsState("incoming")))
        #expect(model.isPresented)
        model.isMinimized = true
        #expect(!model.isPresented)
        await model.perform(.accept)
        model.apply(model.client.state())
        #expect(model.state.call?.phase == .connected)
        #expect(model.isMinimized, "the same call stays folded")
        await model.perform(.mute)
        model.apply(model.client.state())
        #expect(model.state.call?.muted == true)
        await model.perform(.hangUp)
        await model.perform(.close)
        model.apply(model.client.state())
        #expect(!model.isActive)
        model.client.start(ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), false)
        model.apply(model.client.state())
        #expect(model.isPresented)
    }

    @Test func groupControlsActOnTheGroupCall() async {
        let model = CallModel(client: .fixture(Fixtures.callsState("group")))
        await model.perform(.mute)
        await model.perform(.camera)
        model.apply(model.client.state())
        #expect(model.state.group?.muted == true)
        #expect(model.state.group?.cameraOn == true)
        await model.perform(.leaveGroup)
        model.apply(model.client.state())
        #expect(!model.isActive)
    }
}

@MainActor
struct NewCallModelTests {
    @Test func contactsByLetterAndSearched() async {
        let model = NewCallModel(client: .fixture())
        await model.load()
        #expect(model.isLoaded)
        #expect(model.sections.map(\.letter) == ["A", "B", "D", "E", "F", "W", "Z"], "no Mallory: blocked")
        #expect(model.sections.last?.items.first?.shownName == "zed@example.org", "no name: the address")
        #expect(!model.showsAccounts)
        model.query = "ivanov"
        #expect(model.sections.flatMap(\.items).map(\.id.jid) == ["dima@example.org"])
        model.query = "walker@"
        #expect(model.sections.flatMap(\.items).map(\.name) == ["Walker Texas"])
    }

    @Test func callsWithTheMediaAskedButNotDuringACall() async throws {
        let model = NewCallModel(client: .fixture())
        await model.load()
        let bob = try #require(model.contacts.first { $0.id.jid == Fixtures.bob.jid })
        model.call(bob, video: true)
        #expect(model.client.state().call?.peer == bob.id)
        #expect(model.client.state().call?.video == true)
        let first = model.client.state().call?.id
        model.call(bob, video: false)
        #expect(model.client.state().call?.id == first, "a call is under way")
    }
}
