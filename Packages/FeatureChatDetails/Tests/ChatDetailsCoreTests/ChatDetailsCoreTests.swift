import AnotherModels
import AnotherModelsFixtures
@testable import ChatDetailsCore
import Foundation
import Testing

private func chat(_ jid: String) -> ChatID { ChatID(account: Fixtures.account, jid: jid) }

@MainActor
struct ChatDetailsModelTests {
    let room = chat("hiking.club@conference.example.org")

    func model(_ chat: ChatID) async -> ChatDetailsModel {
        let model = ChatDetailsModel(chat: chat, client: .fixture(), header: ChatHeader(title: chat.jid))
        await model.reload()
        return model
    }

    @Test func membersByRankOwnersFirst() async {
        let model = await model(room)
        #expect(model.members.map(\.rank) == [.owner, .admin, .moderator, .member, .reader])
        #expect(model.members[1].isMe)
    }

    @Test func noRankCountsAsAMember() {
        let header = ChatHeader(title: "Room", isRoom: true, members: [
            Occupant(nick: "zed", rank: .none), Occupant(nick: "amy", rank: .member), Occupant(nick: "Me", rank: .none, isMe: true)
        ])
        let model = ChatDetailsModel(chat: room, client: .fixture(), header: header)
        #expect(model.members.map(\.nick) == ["Me", "amy", "zed"])
    }

    @Test func sharingAndWhatMayBeAsked() async {
        let alice = await model(chat(Fixtures.alice.jid))
        #expect(alice.sharing == .mutual)
        #expect(!alice.canRequestSubscription)
        #expect(alice.canStopSharing)

        let frank = await model(chat("frank@example.org"))
        #expect(frank.sharing == .asked)
        #expect(!frank.canRequestSubscription)
        #expect(frank.details.contact?.asksUs == true)
        #expect(!frank.canStopSharing, "their request is answered, not a stop")

        let eve = await model(chat("eve@example.org"))
        #expect(eve.sharing == .weShare)
        #expect(eve.canStopSharing)
        #expect(eve.canRequestSubscription)
    }

    @Test func whoCanBeCalled() async {
        let alice = await model(chat(Fixtures.alice.jid))
        #expect(alice.canCall)
        #expect(!alice.canGroupCall)

        var blocked = alice.header
        blocked.lock = .blocked
        #expect(!ChatDetailsModel(chat: alice.chat, client: .fixture(), header: blocked).canCall)

        let hiking = await model(room)
        #expect(!hiking.canCall)
        #expect(hiking.canGroupCall)
        await hiking.groupCall(video: false)
        #expect(hiking.header.roomCall?.joined == true)
        #expect(!hiking.canGroupCall, "we are in its call already")
    }

    @Test func aWriteIsReadBack() async {
        let model = await model(chat("stranger@example.net"))
        #expect(model.header.stranger)
        await model.requestSubscription()
        #expect(model.sharing == .asked)
        #expect(!model.header.stranger)
        await model.rename("  Stan ")
        #expect(model.details.contact?.rosterName == "Stan")
        #expect(model.header.title == "Stan")
    }

    @Test func aRefusalIsSaidOnce() async {
        let model = await model(room)
        await model.setNick(" Me ")
        #expect(model.error == nil, "the same nick goes nowhere")
        await model.setNick("  ")
        #expect(model.error == "A nickname cannot be empty")
        #expect(model.details.room?.nick == "Me")
    }

    @Test func invitationsTheRoomRefused() async {
        let model = await model(room)
        await model.invite(["carol@example.net", "nobody@nowhere.invalid"])
        #expect(model.refused == ["nobody@nowhere.invalid": "Remote server not found"])
        #expect(model.header.members.contains { $0.jid == "carol@example.net" })
    }

    @Test func followingReadsAgainOnChange() async throws {
        let client = ChatDetailsClient.fixture()
        let model = ChatDetailsModel(chat: room, client: client, header: ChatHeader(title: ""))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        while !model.isLoaded { await Task.yield() }
        try await client.setSubject(room, "Moved to Sunday")
        while model.details.room?.subject != "Moved to Sunday" { await Task.yield() }
    }

    @Test func whatTheRoomLetsUsDoToSomeone() async throws {
        let model = await model(room)
        let bob = try #require(model.header.members.first { $0.nick == "bob" })
        let me = try #require(model.header.members.first { $0.isMe })
        #expect(model.actions(for: bob).contains(.ban))
        #expect(model.actions(for: me).isEmpty)
        await model.perform(.makeModerator, nick: "bob", jid: bob.jid)
        #expect(model.header.members.first { $0.nick == "bob" }?.rank == .moderator)
        await model.perform(.ban, nick: "guest42", jid: "guest@example.org", reason: "  spam ")
        #expect(!model.header.members.contains { $0.nick == "guest42" })
        #expect(model.details.room?.banned?.contains("guest@example.org") == true)
        await model.unban("guest@example.org")
        #expect(model.details.room?.banned?.contains("guest@example.org") == false)
    }

    @Test func settingsAndTheEnd() async {
        let model = await model(room)
        let form = await model.roomForm()
        #expect(form?.fields.first?.variable == "muc#roomconfig_roomname")
        #expect(await model.saveRoomForm(["muc#roomconfig_roomname": ["Walkers"]]))
        #expect(model.header.title == "Walkers")
        await model.destroyRoom(reason: "")
        #expect(model.isGone)
    }

    @Test func leavingClosesThePage() async {
        let model = await model(room)
        #expect(!model.isGone)
        await model.leave()
        #expect(model.isGone)
    }

    @Test func theOnlyOwnerIsWarned() {
        func model(_ members: [Occupant], absent: [AbsentMember] = []) -> ChatDetailsModel {
            var client = ChatDetailsClient.fixture()
            client.details = { _ in ChatDetails(header: ChatHeader(title: "Room", isRoom: true, members: members), room: RoomDetails(absent: absent)) }
            return ChatDetailsModel(chat: room, client: client, header: ChatHeader(title: "Room", isRoom: true, members: members))
        }
        let me = Occupant(nick: "Me", rank: .owner, isMe: true)
        #expect(model([me, Occupant(nick: "amy")]).isLastOwner)
        #expect(!model([me, Occupant(nick: "amy", rank: .owner)]).isLastOwner)
        #expect(!model([Occupant(nick: "Me", rank: .admin, isMe: true)]).isLastOwner, "not an owner at all")
    }

    @Test func theOnlyOwnerCountsOwnersWhoAreAway() async {
        var client = ChatDetailsClient.fixture()
        let members = [Occupant(nick: "Me", rank: .owner, isMe: true)]
        client.details = { _ in
            ChatDetails(header: ChatHeader(title: "Room", isRoom: true, members: members), room: RoomDetails(absent: [AbsentMember(jid: "boss@x.org", rank: .owner)]))
        }
        let model = ChatDetailsModel(chat: room, client: client, header: ChatHeader(title: "Room", isRoom: true, members: members))
        #expect(model.isLastOwner)
        await model.reload()
        #expect(!model.isLastOwner)
    }

    @Test func membersGroupedByRankAndSearched() async {
        let model = await model(room)
        #expect(model.memberGroups.map(\.rank) == [.owner, .admin, .moderator, .member, .reader])
        #expect(model.memberGroups.first { $0.rank == .member }?.members.map(\.nick) == ["bob"])
        model.memberQuery = "example"
        #expect(model.memberGroups.flatMap(\.members).allSatisfy { $0.jid?.contains("example") == true }, "addresses are searched")
        #expect(model.absentMembers.count == 2)
        model.memberQuery = " car "
        #expect(model.memberGroups.isEmpty)
        #expect(model.absentMembers.map(\.jid) == ["carol@example.net"])
        #expect(model.memberJIDs.contains("carol@example.net") && model.memberJIDs.contains(Fixtures.alice.jid), "no one to invite again")
    }

    @Test func aRefusedEncryptionSwitchIsSaidAndPutBack() async {
        struct Refusal: LocalizedError { var errorDescription: String? { "Not all members have keys" } }
        var client = ChatDetailsClient.fixture()
        client.setEncrypted = { _, _ in throw Refusal() }
        let model = ChatDetailsModel(chat: room, client: client, header: ChatHeader(title: ""))
        await model.reload()
        #expect(model.header.encrypted)
        await model.setEncrypted(false)
        #expect(model.error == "Not all members have keys")
        #expect(model.header.encrypted, "the page shows what the server kept")
    }

    @Test func ourRequestAndAnApprovalCanBeTakenBack() async {
        let frank = await model(chat("frank@example.org"))
        #expect(frank.canCancelRequest)
        await frank.cancelRequest()
        #expect(!frank.canCancelRequest)
        #expect(frank.sharing == .neither)

        var client = ChatDetailsClient.fixture()
        client.details = { _ in ChatDetails(header: ChatHeader(title: "Pat"), contact: ContactDetails(subscription: .none, preApproved: true)) }
        let pat = ChatDetailsModel(chat: chat("pat@example.org"), client: client, header: ChatHeader(title: "Pat"))
        await pat.reload()
        #expect(pat.canRevokeApproval)
        client.details = { _ in ChatDetails(header: ChatHeader(title: "Pat"), contact: ContactDetails(subscription: .weShare, preApproved: true)) }
        let shared = ChatDetailsModel(chat: chat("pat@example.org"), client: client, header: ChatHeader(title: "Pat"))
        await shared.reload()
        #expect(!shared.canRevokeApproval, "they see us already: that is Stop sharing")
    }
}

private struct Refusal: LocalizedError {
    var errorDescription: String? { "refused" }
}

/// What the client was asked, in order.
@MainActor
private final class Log {
    var calls: [String] = []
}

@MainActor
struct ChatDetailsWritesTests {
    let room = chat("hiking.club@conference.example.org")

    func model(_ chat: ChatID, client: ChatDetailsClient = .fixture()) async -> ChatDetailsModel {
        let model = ChatDetailsModel(chat: chat, client: client, header: ChatHeader(title: chat.jid))
        await model.reload()
        return model
    }

    @Test func aContactsSharingBlockAndRemovalAreReadBack() async {
        let eve = await model(chat("eve@example.org"))
        await eve.setSharing(false)
        #expect(eve.sharing == .neither)
        await eve.setBlocked(true)
        #expect(eve.header.lock == .blocked)
        #expect(!eve.canCall)
        #expect(!eve.isGone)
        await eve.removeContact()
        #expect(eve.header.stranger)
        #expect(eve.details.contact?.blocked == true, "removing keeps the block")
        #expect(eve.isGone, "their chat goes too, and its page")
    }

    @Test func aMuteAndTheNotificationsAreReadBack() async {
        let model = await model(room)
        await model.mute(.hour)
        #expect(model.details.mute != nil)
        await model.setNotify(.all)
        #expect(model.details.mute == nil)
        #expect(model.details.notify == .all)
    }

    @Test func spamTheTimerThePictureAndTheAvatarGoToTheClient() async {
        let log = Log()
        var client = ChatDetailsClient.fixture()
        client.reportSpam = { _ in log.calls.append("spam") }
        client.setEphemeral = { _, seconds in log.calls.append("ephemeral \(seconds)") }
        client.setRoomAvatar = { _, image in log.calls.append("avatar \(image?.count ?? -1)") }
        client.refreshAvatar = { _ in log.calls.append("refresh") }
        let model = await model(chat(Fixtures.alice.jid), client: client)
        await model.reportSpam()
        await model.setEphemeral(86400)
        await model.setRoomAvatar(Data([1, 2]))
        await model.setRoomAvatar(nil)
        await model.refreshAvatar()
        #expect(log.calls == ["spam", "ephemeral 86400", "avatar 2", "avatar -1", "refresh"])
    }

    @Test func onlyAOneToOneOffersCommands() async {
        let log = Log()
        var client = ChatDetailsClient.fixture()
        client.commands = { chat in
            log.calls.append(chat.jid)
            return [BotCommand(node: "help", name: "Help")]
        }
        let hiking = await model(room, client: client)
        await hiking.loadCommands()
        #expect(hiking.commands.isEmpty)
        let me = await model(chat(Fixtures.account), client: client)
        await me.loadCommands()
        #expect(me.commands.isEmpty, "nor the chat with ourselves")
        let bot = await model(chat("bot@example.org"), client: client)
        await bot.loadCommands()
        #expect(bot.commands.map(\.node) == ["help"])
        #expect(log.calls == ["bot@example.org"])
    }

    @Test func aNewTopicIsReadBackAndTheSameOneGoesNowhere() async {
        let log = Log()
        var client = ChatDetailsClient.fixture()
        let fixture = client.setSubject
        client.setSubject = { chat, subject in
            log.calls.append(subject)
            try await fixture(chat, subject)
        }
        let model = await model(room, client: client)
        await model.setSubject(" Saturday: the ridge, 9:00 at the station ")
        await model.setSubject(" Sunday instead ")
        #expect(log.calls == ["Sunday instead"])
        #expect(model.details.room?.subject == "Sunday instead")
    }

    @Test func aRemovedRoomClosesThePage() async {
        let model = await model(room)
        await model.removeRoom()
        #expect(model.isGone)
    }

    @Test func aRemovalWhileAnotherWriteRunsLeavesThePageOpen() async {
        let (gate, open) = AsyncStream<Void>.makeStream()
        var client = ChatDetailsClient.fixture()
        client.setSubject = { _, _ in for await _ in gate {} }
        let model = await model(room, client: client)
        let writing = Task { await model.setSubject("Sunday instead") }
        while !model.isWorking { await Task.yield() }
        await model.removeRoom()
        #expect(!model.isGone)
        open.finish()
        await writing.value
    }

    @Test func settingsTheRoomWillNotGiveAreSaid() async {
        var client = ChatDetailsClient.fixture()
        client.roomForm = { _ in throw Refusal() }
        let model = await model(room, client: client)
        #expect(await model.roomForm() == nil)
        #expect(model.error == "refused")
    }

    @Test func aCancelledWriteSaysNothingAndDidNotGoThrough() async {
        var client = ChatDetailsClient.fixture()
        client.saveRoomForm = { _, _ in throw CancellationError() }
        let model = await model(room, client: client)
        #expect(await model.saveRoomForm(["muc#roomconfig_roomname": ["Walkers"]]) == false)
        #expect(model.error == nil)
        #expect(!model.isWorking)
    }

    @Test func aMemberGroupIsKnownByItsRank() async {
        let model = await model(room)
        #expect(model.memberGroups.map(\.id) == model.memberGroups.map(\.rank))
    }
}
