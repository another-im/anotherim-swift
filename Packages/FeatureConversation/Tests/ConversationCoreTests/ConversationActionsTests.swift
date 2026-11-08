import AnotherModels
import AnotherModelsFixtures
@testable import ConversationCore
import Foundation
import Testing

private let chat = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)
private let room = ChatID(account: Fixtures.account, jid: "hiking@conference.example.org")

private struct Refusal: LocalizedError {
    var errorDescription: String? { "refused" }
}

/// What the client was asked, in order.
@MainActor
private final class Log {
    var calls: [String] = []
}

private func message(_ key: Int64, _ sender: Sender = Fixtures.alice, kind: MessageItem.Kind = .text, body: String = "hi") -> MessageItem {
    MessageItem(key: key, sender: sender, kind: kind, body: body)
}

/// Every write the backend may refuse, refused.
@MainActor
private func refusing(_ client: ConversationClient = .fixture()) -> ConversationClient {
    var client = client
    client.send = { _, _ in throw Refusal() }
    client.edit = { _, _, _ in throw Refusal() }
    client.react = { _, _, _ in throw Refusal() }
    client.sendFiles = { _, _, _ in throw Refusal() }
    client.sendVoice = { _, _, _ in throw Refusal() }
    client.sendVideoNote = { _, _, _ in throw Refusal() }
    client.acceptInvitation = { _, _ in throw Refusal() }
    client.declineInvitation = { _, _ in throw Refusal() }
    client.setPinned = { _, _, _ in throw Refusal() }
    client.setSharedPin = { _, _, _ in throw Refusal() }
    client.deleteForMe = { _, _ in throw Refusal() }
    client.addContact = { _ in throw Refusal() }
    client.block = { _ in throw Refusal() }
    client.unblock = { _ in throw Refusal() }
    client.rejoin = { _, _, _ in throw Refusal() }
    client.groupCall = { _, _ in throw Refusal() }
    client.vote = { _, _, _ in throw Refusal() }
    client.closePoll = { _, _ in throw Refusal() }
    client.reportSpam = { _ in throw Refusal() }
    client.scheduledMessages = { _ in throw Refusal() }
    client.sendScheduledNow = { _, _ in throw Refusal() }
    client.cancelScheduled = { _, _ in throw Refusal() }
    client.stickerCatalogue = { _ in throw Refusal() }
    client.importStickers = { _, _ in throw Refusal() }
    client.removeStickers = { _, _ in throw Refusal() }
    client.sendSticker = { _, _, _ in throw Refusal() }
    client.selectAction = { _, _, _ in throw Refusal() }
    client.revisions = { _, _ in throw Refusal() }
    return client
}

@MainActor
struct ConversationRefusalTests {
    /// Each action whose write the backend refuses says so in `error`.
    @Test func everyRefusalIsSaid() async {
        var header = ChatHeader(title: "Hiking", isRoom: true)
        header.canSchedule = true
        let model = ConversationModel(chat: room, client: refusing(.fixture(header: header)), header: header)
        let poll = Poll(id: "p1", question: "When?", options: [Poll.Option(emoji: "1️⃣", label: "Sat")])
        let pack = StickerPack(id: "pack", name: "Pack", stickers: [.init(id: "s1")], uri: "xmpp:pack")
        let scheduled = ScheduledMessage(key: 7, preview: MessagePreview(text: "later"), date: .distantFuture)
        let row = message(1)
        var stored = row
        stored.rowID = "r1"
        let file = URL(fileURLWithPath: "/tmp/note.ogg")
        let actions: [(String, () async -> Void)] = [
            ("react", { await model.react("👍", to: row) }),
            ("vote", { await model.vote([0], in: poll) }),
            ("close poll", { await model.close(poll) }),
            ("pin", { await model.setPinned(1, true) }),
            ("accept", { await model.accept(row) }),
            ("decline", { await model.decline(row) }),
            ("add contact", { await model.addContact() }),
            ("block", { await model.block() }),
            ("unblock", { await model.unblock() }),
            ("report", { await model.reportSpam() }),
            ("rejoin", { await model.rejoin(nick: "me") }),
            ("group call", { await model.groupCall(video: false) }),
            ("voice", { await model.sendVoice(file, duration: 2) }),
            ("video note", { await model.sendVideoNote(file, duration: 2) }),
            ("sticker", { await model.send(pack.stickers[0], from: pack) }),
            ("catalogue", { await model.loadCatalogue() }),
            ("hold pack", { await model.setHeld(pack, true) }),
            ("drop pack", { await model.setHeld(pack, false) }),
            ("scheduled", { await model.loadScheduled() }),
            ("send now", { await model.sendScheduledNow(scheduled) }),
            ("cancel scheduled", { await model.cancelScheduled(scheduled) }),
            ("bot button", { await model.press(QuickAction(id: "a", label: "A"), on: row) }),
            ("bot reply", { await model.send(QuickResponse(label: "Yes", value: "yes")) }),
            ("pin for everyone", { await model.setPinnedForEveryone("r1", true) }),
            ("delete for me", { await model.deleteForMe([stored]) })
        ]
        for (name, action) in actions {
            model.error = nil
            await action()
            #expect(model.error == "refused", "\(name)")
        }
        #expect(await model.revisions(of: row).isEmpty, "a refused history reads as none")
    }

    /// A failed send puts the words and the files back in the composer.
    @Test func aRefusedSendGivesTheComposerBack() async {
        let model = ConversationModel(chat: chat, client: refusing())
        model.composer.text = "lost?"
        await model.send()
        #expect(model.composer.text == "lost?")
        #expect(model.error == "refused")

        model.error = nil
        model.composer.files = [OutgoingFile(url: URL(fileURLWithPath: "/tmp/a.jpg"), name: "a.jpg", mime: "image/jpeg", size: 3)]
        await model.send()
        #expect(model.composer.files.count == 1)
        #expect(model.error == "refused")

        model.error = nil
        model.startEditing(message(5, Fixtures.me, body: "old"))
        model.composer.text = "new"
        await model.send()
        #expect(model.composer.text == "new")
        #expect(model.error == "refused")
    }
}

@MainActor
struct ConversationPassThroughTests {
    @Test func theQuietActionsReachTheClient() async {
        let log = Log()
        var client = ConversationClient.fixture()
        client.retract = { _, message in log.calls.append("retract \(message.key)") }
        client.forward = { _, message, to in log.calls.append("forward \(message.key) \(to.jid)") }
        client.setEncrypted = { _, on in log.calls.append("encrypted \(on)") }
        client.fetchMedia = { _, message, index in log.calls.append("fetch \(message.key) \(index)") }
        client.media = { _, _, _ in .remote }
        let model = ConversationModel(chat: chat, client: client)
        let row = message(3, Fixtures.me)

        await model.retract(row)
        await model.forward(row, to: ChatID(account: Fixtures.account, jid: "bob@example.org"))
        await model.setEncrypted(false)
        await model.fetchMedia(row, 1)
        #expect(await model.media(row, 0) == .remote)
        #expect(await model.readers(of: row) == ["Alice", "bob"])
        #expect(await model.revisions(of: row).map(\.body) == ["Edited: see you at 8"])
        var changes = model.mediaChanges(row, 0).makeAsyncIterator()
        #expect(await changes.next() == nil)
        #expect(log.calls == ["retract 3", "forward 3 bob@example.org", "encrypted false", "fetch 3 1"])
    }

    @Test func aFileGoesWithItsCaption() async {
        let log = Log()
        var client = ConversationClient.fixture()
        client.sendFiles = { _, files, caption in log.calls.append("\(files.map(\.name)) \(caption)") }
        let model = ConversationModel(chat: chat, client: client)
        model.composer.text = "  the route  "
        model.composer.files = [OutgoingFile(url: URL(fileURLWithPath: "/tmp/r.jpg"), name: "r.jpg", mime: "image/jpeg", size: 3)]
        await model.send()
        #expect(log.calls == ["[\"r.jpg\"] the route"])
        #expect(model.composer == Composer())
    }

    @Test func aPollWithNoIDYetSendsNothing() async {
        let log = Log()
        var client = ConversationClient.fixture()
        client.vote = { _, _, _ in log.calls.append("vote") }
        client.closePoll = { _, _ in log.calls.append("close") }
        let model = ConversationModel(chat: room, client: client)
        let poll = Poll(id: "", question: "?", options: [])
        await model.vote([0], in: poll)
        await model.close(poll)
        #expect(log.calls.isEmpty)
    }

    @Test func packsAreReadAgainAfterAChange() async {
        let log = Log()
        var client = ConversationClient.fixture()
        client.stickerPacks = { _ in log.calls.append("packs"); return [] }
        client.stickerCatalogue = { _ in log.calls.append("catalogue"); return [StickerPack(id: "p", name: "P")] }
        client.importStickers = { _, uri in log.calls.append("import \(uri)") }
        let model = ConversationModel(chat: chat, client: client)
        await model.loadCatalogue()
        await model.setHeld(StickerPack(id: "p", name: "P", uri: "xmpp:p"), true)
        #expect(log.calls == ["catalogue", "import xmpp:p", "packs", "catalogue"])
        #expect(model.stickerCatalogue.map(\.id) == ["p"])
    }

    @Test func scheduledMessagesAreReadAgainAfterSendingOrCancelling() async {
        let log = Log()
        var client = ConversationClient.fixture()
        client.scheduledMessages = { _ in log.calls.append("list"); return [] }
        client.sendScheduledNow = { _, key in log.calls.append("now \(key)") }
        client.cancelScheduled = { _, key in log.calls.append("cancel \(key)") }
        let model = ConversationModel(chat: chat, client: client)
        let scheduled = ScheduledMessage(key: 9, preview: MessagePreview(text: "x"), date: .distantFuture)
        await model.sendScheduledNow(scheduled)
        await model.cancelScheduled(scheduled)
        #expect(log.calls == ["now 9", "list", "cancel 9", "list"])
    }
}

@MainActor
struct ConversationStateTests {
    @Test func peekReadsWithoutReading() async throws {
        let model = ConversationModel(chat: chat, client: .fixture())
        await model.peek()
        #expect(model.readOnly)
        #expect(model.header.title == Fixtures.alice.name)
        #expect(!model.window.messages.isEmpty)
        let before = try #require(model.window.messages.last)
        model.saw(before)
        #expect(model.lastReadByPeer != nil, "the peer's mark falls on one of ours")
    }

    @Test func aSeenMessageIsMarkedReadAMomentLater() async throws {
        let log = Log()
        var client = ConversationClient.fixture()
        client.markRead = { _, key in log.calls.append("read \(key)") }
        let model = ConversationModel(chat: chat, client: client)
        model.saw(message(10))
        model.saw(message(20))
        model.saw(message(15))
        model.saw(message(30, Fixtures.me))
        try await Task.sleep(for: .milliseconds(600))
        #expect(log.calls == ["read 20"], "one mark for a fast scroll; older and ours mark nothing")
    }

    @Test func closingStopsTypingAndEmptyWordsAreActive() async throws {
        let log = Log()
        var client = ConversationClient.fixture()
        client.chatState = { _, state in log.calls.append(state) }
        let model = ConversationModel(chat: chat, client: client)
        model.textChanged("he")
        model.textChanged("")
        model.textChanged("x")
        model.close()
        for _ in 0..<100 where log.calls.count < 4 { await Task.yield() }
        #expect(log.calls == ["composing", "active", "composing", "inactive"])
    }

    @Test func cancellingAnEditEmptiesTheFieldAndAReplyKeepsIt() {
        let model = ConversationModel(chat: chat, client: .fixture())
        model.startEditing(message(1, Fixtures.me, body: "typo"))
        model.cancelMode()
        #expect(model.composer.text == "")
        model.composer.text = "kept"
        model.reply(to: message(2))
        model.cancelMode()
        #expect(model.composer.text == "kept")
        #expect(model.composer.mode == .new)
    }

    @Test func searchFindsTheWordsAndNothingForNoWords() async {
        let model = ConversationModel(chat: chat, client: .fixture())
        model.searchQuery = "forecast"
        await model.search()
        #expect(!model.searchHits.isEmpty)
        model.searchQuery = "  "
        await model.search()
        #expect(model.searchHits.isEmpty)
    }

    @Test func selectingAndDeletingTheSelection() async {
        let log = Log()
        var client = ConversationClient.fixture(rows: [message(1), message(2, Fixtures.me), message(3, Fixtures.me)])
        client.retract = { _, message in log.calls.append("retract \(message.key)") }
        let model = ConversationModel(chat: chat, client: client)
        await model.window.open()
        let rows = model.window.messages
        for row in rows { model.toggleSelected(row) }
        model.toggleSelected(rows[2])
        #expect(model.selectedMessages.map(\.key) == [1, 2])
        await model.retractSelected()
        #expect(log.calls == ["retract 2"], "only ours go")
        #expect(model.selection == nil)
        #expect(model.selectedMessages.isEmpty)
    }

    @Test func jumpingToTheNewestAsksTheTranscript() async {
        let model = ConversationModel(chat: chat, client: .fixture())
        await model.window.open()
        model.isFollowing = false
        await model.jumpToNewest()
        #expect(model.isFollowing)
        #expect(model.newestRequests == 1)
    }

    @Test func whatEachKindOfMessageAllows() {
        let model = ConversationModel(chat: chat, client: .fixture())
        let notice = message(1, kind: .notice)
        let retracted = message(2, Fixtures.me, kind: .retracted)
        let sticker = message(3, kind: .sticker(emoji: nil))
        #expect(!model.canPin(notice))
        #expect(model.canPin(sticker))
        #expect(model.canForward(sticker))
        #expect(!model.canForward(notice))
        #expect(!model.canReact(notice))
        #expect(!model.canRetract(retracted))
        #expect(!model.canCopy(retracted))
        #expect(!model.isPinned(3))
        #expect(!model.canDeleteForMe(sticker), "a row not stored has no id to delete")
        #expect(!model.canPinForEveryone(sticker))
    }

    /// Ours and everyone's pins: what each menu offers, and who may pin for everyone.
    @Test func pinsForEveryone() async {
        var row = message(5)
        row.rowID = "r5"
        var header = Fixtures.aliceHeader
        header.pinned = [PinnedMessage(key: 5, preview: MessagePreview(text: "hi"), sharedID: "r5", own: false)]
        let model = ConversationModel(chat: chat, client: .fixture(header: header), header: header)
        #expect(model.canDeleteForMe(row))
        #expect(model.canPinForEveryone(row))
        #expect(model.isPinnedForEveryone(5))
        #expect(!model.isPinned(5), "everyone's pin is not our own")

        var stranger = header
        stranger.stranger = true
        #expect(!ConversationModel(chat: chat, client: .fixture(), header: stranger).canPinForEveryone(row), "not with a stranger")
        var selfChat = header
        selfChat.isSelf = true
        #expect(!ConversationModel(chat: chat, client: .fixture(), header: selfChat).canPinForEveryone(row), "nor in the chat with ourselves")

        let roomHeader = { (rank: Occupant.Rank) in
            ChatHeader(title: "Hiking", isRoom: true, members: [Occupant(nick: "me", rank: rank, isMe: true)])
        }
        let member = ConversationModel(chat: room, client: .fixture(), header: roomHeader(.member))
        #expect(!member.canPinForEveryone(row))
        let moderator = ConversationModel(chat: room, client: .fixture(), header: roomHeader(.moderator))
        #expect(moderator.canPinForEveryone(row))
    }

    @Test func deletingForMeTakesTheRowsAway() async throws {
        let model = ConversationModel(chat: chat, client: .fixture())
        await model.window.open()
        let task = Task { await model.run() }
        defer { task.cancel() }
        let last = try #require(model.window.messages.last)
        model.selection = [last.key]
        await model.deleteSelectedForMe()
        for _ in 0 ..< 50 where model.window.messages.contains(where: { $0.key == last.key }) { await Task.yield() }
        #expect(!model.window.messages.contains { $0.key == last.key })
        #expect(model.selection == nil)
    }

    @Test func aRoomAuthorsPrivateAddressAndAMention() {
        let header = ChatHeader(title: "Hiking", isRoom: true, members: [
            Occupant(nick: "ann", jid: "ann@example.org"), Occupant(nick: "me", isMe: true)
        ])
        let model = ConversationModel(chat: room, client: .fixture(header: header), header: header)
        #expect(model.privateAddress(of: message(1, Sender(jid: "\(room.jid)/ann", name: "ann"))) == "ann@example.org")
        #expect(model.privateAddress(of: message(2, Fixtures.me)) == nil)
        model.composer.text = "hey"
        model.mention("ann")
        #expect(model.composer.text == "hey @ann ")
    }

    @Test func aFailedSendCanGoAgainAndPlainWhenOMEMOFailed() async {
        let log = Log()
        var client = ConversationClient.fixture()
        client.resend = { _, message in log.calls.append("resend \(message.key)") }
        client.sendPlaintext = { _, message in log.calls.append("plain \(message.key)") }
        let model = ConversationModel(chat: chat, client: client)
        var failed = message(4, Fixtures.me)
        failed.delivery = .failed
        failed.encryptFailed = true
        failed.encryption = .omemo
        await model.resend(failed)
        await model.sendPlaintext(failed)
        await model.resend(message(5, Fixtures.me))
        await model.sendPlaintext(message(5, Fixtures.me))
        #expect(log.calls == ["resend 4", "plain 4"])
    }

    @Test func aDraftFromElsewhereFillsAnEmptyField() async {
        var client = ConversationClient.fixture()
        client.draft = { _ in ("from the Mac", Fixtures.now) }
        client.events = { _ in AsyncStream { $0.finish() } }
        let model = ConversationModel(chat: chat, client: client)
        await model.run()
        #expect(model.composer.text == "from the Mac")
    }
}
