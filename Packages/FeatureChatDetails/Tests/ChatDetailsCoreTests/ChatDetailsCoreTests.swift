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
}
