import AnotherModels
import AnotherModelsFixtures
@testable import ConversationCore
import Foundation
import Testing

private let chat = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)
private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
}

private func say(_ sender: Sender, minutes: Double, _ body: String = "hi", kind: MessageItem.Kind = .text) -> MessageItem {
    MessageItem(key: Int64((Fixtures.now.timeIntervalSince1970 + minutes * 60) * 1_000_000), sender: sender, kind: kind, body: body)
}

struct TranscriptLayoutTests {
    private let ann = Sender(jid: "room@x.org/ann", name: "ann")
    private let bob = Sender(jid: "room@x.org/bob", name: "bob")

    @Test func runsJoinOneAuthorCloseInTimeWithNameOnTheFirstAndPictureOnTheLast() {
        let messages = [
            say(ann, minutes: 0), say(ann, minutes: 1), say(ann, minutes: 2),
            say(ann, minutes: 9),
            say(bob, minutes: 10),
            say(Fixtures.me, minutes: 11)
        ]
        let rows = TranscriptLayout.rows(messages, inRoom: true, calendar: utc)
        #expect(rows.first?.day == utc.startOfDay(for: messages[0].date))
        #expect(rows.dropFirst().allSatisfy { $0.day == nil })
        let bubbles = rows.compactMap { if case .message(let row) = $0.item { row } else { nil } }
        #expect(bubbles.map(\.isFirst) == [true, false, false, true, true, true])
        #expect(bubbles.map(\.isLast) == [false, false, true, true, true, true], "five minutes apart break the run")
        #expect(bubbles.map(\.showsName) == [true, false, false, true, true, false])
        #expect(bubbles.map(\.showsAvatar) == [false, false, true, true, true, false])
        #expect(bubbles.last?.reservesAvatar == false, "ours have no picture")
    }

    @Test func daysEventsAndTheUnreadDivider() {
        let messages = [
            say(Fixtures.alice, minutes: -60 * 24), say(Fixtures.me, minutes: 0),
            say(Fixtures.alice, minutes: 1), say(Fixtures.alice, minutes: 2),
            say(Fixtures.alice, minutes: 3, kind: .call(CallLog(outcome: .missed, outgoing: false)))
        ]
        let rows = TranscriptLayout.rows(messages, inRoom: false, unreadAfter: messages[1].key, calendar: utc)
        let kinds = rows.map { row -> String in
            let head = (row.day == nil ? "" : "day ") + (row.unreadAbove ? "unread " : "")
            switch row.item {
            case .message: return head + "msg"
            case .event: return head + "event"
            case .notices: return head + "notices"
            }
        }
        #expect(kinds == ["day msg", "day msg", "unread msg", "msg", "event"])
        guard case .message(let first) = rows[2].item else { return #expect(Bool(false)) }
        #expect(first.isFirst, "the divider breaks a run")
        #expect(rows.map(\.id) == messages.map(\.id), "every row is a message's")
    }

    @Test func noticesInARowFoldUnderTheNewestsIdBrokenByAnythingElseADayOrTheDivider() throws {
        let notice = MessageItem.Kind.notice
        let messages = [
            say(Fixtures.alice, minutes: -60 * 24, kind: notice),
            say(Fixtures.alice, minutes: 0, kind: notice), say(Fixtures.alice, minutes: 1, kind: notice), say(Fixtures.alice, minutes: 2, kind: notice),
            say(Fixtures.alice, minutes: 3),
            say(Fixtures.alice, minutes: 4, kind: notice),
            say(Fixtures.alice, minutes: 5, kind: .call(CallLog(outcome: .missed, outgoing: false))),
            say(Fixtures.alice, minutes: 6, kind: notice), say(Fixtures.alice, minutes: 7, kind: notice)
        ]
        let rows = TranscriptLayout.rows(messages, inRoom: false, unreadAfter: messages[7].key, calendar: utc)
        let folded = rows.map(\.messages.count)
        #expect(folded == [1, 3, 1, 1, 1, 1, 1], "a new day and the divider start a fold of their own")
        #expect(rows[1].id == messages[3].id, "a fold goes by its newest")
        #expect(rows[1].day != nil)
        guard case .notices = rows[1].item else { return #expect(Bool(false)) }
        guard case .event = rows[3].item else { return #expect(Bool(false)) }

        // A page of older notices arriving above joins the fold; its id stays.
        let later = TranscriptLayout.rows(Array(messages[2...4]), inRoom: false, calendar: utc)
        let earlier = TranscriptLayout.rows(Array(messages[1...4]), inRoom: false, calendar: utc)
        let first = try #require(later.first)
        #expect(earlier.first?.id == first.id)
        #expect(earlier.first?.messages.count == 3)
    }
}

@MainActor
struct ConversationModelTests {
    @Test func opensSendsRepliesAndEdits() async throws {
        let model = ConversationModel(chat: chat, client: .fixture())
        let run = Task { await model.run() }
        defer { run.cancel() }
        while model.window.messages.isEmpty { await Task.yield() }
        #expect(model.header.title == "Alice Smith")
        #expect(model.rows.contains { $0.unreadAbove })

        let quoted = try #require(model.window.messages.last { !$0.sender.isMe && $0.kind == .text })
        model.reply(to: quoted)
        model.textChanged("on my way")
        await model.send()
        #expect(model.composer == Composer())
        while model.window.messages.last?.body != "on my way" { await Task.yield() }
        let sent = try #require(model.window.messages.last)
        #expect(sent.reply?.key == quoted.key)

        model.startEditing(sent)
        #expect(model.composer.text == "on my way")
        model.textChanged("on my way, 5 min")
        await model.send()
        while model.window.messages.last?.body != "on my way, 5 min" { await Task.yield() }
        #expect(model.window.messages.last?.edited == true)
        #expect(model.lastOwnEditable?.key == sent.key)
    }

    /// The screen's task cancelled as it settles (#25): the header and the
    /// first page still load, as the live client gives a stranger's header
    /// and no page to a cancelled task.
    @Test func aRunCancelledAtOnceStillLoads() async {
        var client = ConversationClient.fixture()
        let header = client.header, history = client.history
        client.header = { Task.isCancelled ? ChatHeader(title: "stranger") : await header($0) }
        client.history = { try Task.checkCancellation(); return try await history($0, $1, $2) }
        let model = ConversationModel(chat: chat, client: client)
        let run = Task { await model.run() }
        run.cancel()
        await run.value
        #expect(model.header.title == "Alice Smith")
        #expect(!model.window.messages.isEmpty)
    }

    @Test func aFailedSendGivesTheWordsBack() async {
        var client = ConversationClient.fixture()
        client.send = { _, _ in throw URLError(.notConnectedToInternet) }
        let model = ConversationModel(chat: chat, client: client)
        model.textChanged("hello")
        await model.send()
        #expect(model.composer.text == "hello")
        #expect(model.error != nil)
    }

    @Test func mentionsAndTheirSuggestions() {
        let model = ConversationModel(chat: ChatID(account: Fixtures.account, jid: "hike@rooms.x.org"), client: .fixture(), header: ChatHeader(title: "Hike", isRoom: true, members: Fixtures.occupants))
        model.textChanged("hi @Al")
        #expect(model.mentionSuggestions.map(\.nick) == ["Alice"])
        model.complete(Fixtures.occupants[0])
        #expect(model.composer.text == "hi @Alice ")
        let mentions = model.mentions(in: "hi @Alice and @bob")
        #expect(mentions.map(\.range) == [4 ..< 9, 15 ..< 18])
        #expect(mentions.map(\.target) == ["hike@rooms.x.org/Alice", "hike@rooms.x.org/bob"])
    }

    @Test func typingComesAndGoes() async {
        let start = Fixtures.now
        let clock = Clock(start)
        let model = ConversationModel(chat: chat, client: .fixture(), now: { clock.now })
        await model.handle(.chatState(nick: nil, state: "composing"))
        #expect(model.typing == [""])
        await model.handle(.chatState(nick: nil, state: "paused"))
        #expect(model.typing == [""], "paused lingers")
        clock.now = start.addingTimeInterval(4)
        await model.handle(.chatState(nick: "x", state: "gone"))
        #expect(model.typing.isEmpty)
    }

    @Test func permissionsFollowTheKind() {
        let model = ConversationModel(chat: chat, client: .fixture())
        let mine = Fixtures.transcript.last { $0.sender.isMe && $0.delivery == .read && $0.kind == .text }
        let retracted = Fixtures.transcript.first { $0.kind == .retracted }
        #expect(mine.map(model.canEdit) == true)
        #expect(retracted.map(model.canReply) == false)
        #expect(retracted.map(model.canCopy) == false)
        #expect(retracted.map(model.canPin) == false)
    }

    @Test func aScheduledSendCarriesItsTimeOnlyWhereTheChatTakesOne() async {
        var client = ConversationClient.fixture()
        var sent: OutgoingText?
        client.send = { _, text in sent = text }
        var header = Fixtures.aliceHeader
        let closed = ConversationModel(chat: chat, client: client, header: header)
        #expect(!closed.canSchedule)
        header.canSchedule = true
        let model = ConversationModel(chat: chat, client: client, header: header)
        #expect(model.canSchedule)
        let later = Date(timeIntervalSince1970: 2_000_000_000)
        model.textChanged("at eight")
        await model.send(at: later)
        #expect(sent?.at == later)
    }

    @Test func aBotsButtonsAndRepliesOnlyWhereTheyCanGo() async throws {
        var bot = try #require(Fixtures.history().last { !$0.sender.isMe && $0.kind == .text })
        bot.encryption = .none
        bot.actions = [QuickAction(id: "a1", label: "Yes")]
        bot.responses = [QuickResponse(label: "Later", value: "/later")]
        var sealed = bot
        sealed.encryption = .omemo
        let model = ConversationModel(chat: chat, client: .fixture(rows: [bot]))
        let run = Task { await model.run() }
        defer { run.cancel() }
        while model.window.messages.isEmpty { await Task.yield() }
        #expect(model.actions(of: bot).map(\.id) == ["a1"])
        #expect(model.actions(of: sealed).isEmpty, "a press would name it in the clear")
        #expect(model.quickResponses.map(\.value) == ["/later"])
    }

    @Test func aLinkIsOfferedOnlyWhenPreviewsOfOursAreOnAndTheCrossSendsItBare() async throws {
        #expect(ConversationModel.firstLink("see https://example.org/a?b=1, ok") == URL(string: "https://example.org/a?b=1"))
        #expect(ConversationModel.firstLink("http://plain.org") == nil)
        var client = ConversationClient.fixture()
        var sent: OutgoingText?
        client.send = { _, text in sent = text }
        #expect(ConversationModel(chat: chat, client: client).previewLink == nil, "the setting is off")
        client.attachesLinkPreviews = { true }
        let model = ConversationModel(chat: chat, client: client)
        model.textChanged("look https://example.org")
        #expect(model.previewLink?.host == "example.org")
        model.declinePreview()
        #expect(model.previewLink == nil)
        await model.send()
        #expect(sent?.linkPreview == false)
        model.textChanged("again https://example.org")
        await model.send()
        #expect(sent?.linkPreview == true, "a new draft offers it again")
    }

    @Test func pinsComeNewestFirstAndGo() async throws {
        let model = ConversationModel(chat: chat, client: .fixture())
        let run = Task { await model.run() }
        defer { run.cancel() }
        while model.window.messages.isEmpty { await Task.yield() }
        let said = model.window.messages.filter { $0.kind == .text }
        let (first, second) = (try #require(said.first), try #require(said.last))
        await model.setPinned(first.key, true)
        await model.setPinned(second.key, true)
        while model.header.pinned.count < 2 { await Task.yield() }
        #expect(model.header.pinned.map(\.key) == [second.key, first.key])
        #expect(model.isPinned(first.key))
        await model.setPinned(first.key, false)
        while model.isPinned(first.key) { await Task.yield() }
        #expect(model.header.pinned.map(\.key) == [second.key])
    }
}

@MainActor
struct RoomAndActionTests {
    private let room = ChatID(account: Fixtures.account, jid: "hike@rooms.x.org")
    private var roomHeader: ChatHeader { ChatHeader(title: "Hike", isRoom: true, callable: false, members: Fixtures.occupants) }

    @Test func mentionAndPrivateAddressOfARoomAuthor() {
        let model = ConversationModel(chat: room, client: .fixture(), header: roomHeader)
        model.textChanged("look")
        model.mention("bob")
        #expect(model.composer.text == "look @bob ")
        model.mention("Alice")
        #expect(model.composer.text == "look @bob @Alice ")
        let fromBob = MessageItem(key: 1, sender: Sender(jid: "hike@rooms.x.org/bob", name: "bob"))
        let fromDima = MessageItem(key: 2, sender: Sender(jid: "hike@rooms.x.org/Dima", name: "Dima"))
        #expect(model.privateAddress(of: fromBob) == Fixtures.bob.jid)
        #expect(model.privateAddress(of: fromDima) == nil, "the room hides Dima's address")
    }

    @Test func callsNeedSomeoneOnlineAndNotBlocked() async {
        let model = ConversationModel(chat: chat, client: .fixture(), header: ChatHeader(title: "Alice"))
        #expect(model.canCall && !model.canGroupCall)
        await model.handle(.online(false))
        #expect(!model.canCall)
        await model.handle(.online(true))
        await model.handle(.header(ChatHeader(title: "Alice", lock: .blocked)))
        #expect(!model.canCall)

        let group = ConversationModel(chat: room, client: .fixture(), header: roomHeader)
        #expect(group.canGroupCall && !group.canCall)
        var inCall = roomHeader
        inCall.roomCall = RoomCall(room: "call@x.org", count: 2, joined: true)
        await group.handle(.header(inCall))
        #expect(!group.canGroupCall, "already in it")
    }

    @Test func aBlockedChatTakesNothingBackAndAnEncryptionFailureGoesOutInTheClear() async {
        var sentPlain: [Int64] = []
        var client = ConversationClient.fixture()
        client.sendPlaintext = { _, message in sentPlain.append(message.key) }
        let model = ConversationModel(chat: chat, client: client, header: ChatHeader(title: "Alice"))
        var failed = MessageItem(key: 7, sender: Fixtures.me, delivery: .failed, encryption: .omemo)
        #expect(model.canRetract(failed) && model.canResend(failed))
        #expect(!model.canSendPlaintext(failed), "not an encryption failure")
        failed.encryptFailed = true
        #expect(model.canSendPlaintext(failed))
        await model.sendPlaintext(failed)
        #expect(sentPlain == [7])
        await model.handle(.header(ChatHeader(title: "Alice", lock: .blocked)))
        #expect(!model.canRetract(failed) && !model.canResend(failed) && !model.canSendPlaintext(failed))
    }

    @Test func aSilentSendSaysSoAndARoomNoticeStaysUntilDismissed() async {
        var sent: [OutgoingText] = []
        var client = ConversationClient.fixture()
        client.send = { _, message in sent.append(message) }
        let model = ConversationModel(chat: chat, client: client)
        model.textChanged("shh")
        await model.send(silent: true)
        #expect(sent.map(\.silent) == [true])
        await model.handle(.roomNotice(.declined(who: "bob@x.org", reason: "")))
        #expect(model.notice == .declined(who: "bob@x.org", reason: ""))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.notice != nil)
    }

    @Test func theFieldTakesTheFocusOnOpenOnlyWhenAskedAndOpen() async {
        var client = ConversationClient.fixture()
        #expect(!ConversationModel(chat: chat, client: client).focusesOnOpen, "off by default")
        client.focusesOnOpen = { true }
        let model = ConversationModel(chat: chat, client: client)
        #expect(model.focusesOnOpen)
        await model.handle(.header(ChatHeader(title: "Alice", lock: .blocked)))
        #expect(!model.focusesOnOpen, "no field to type in")
    }

    @Test func rejoinPassesTheNickOrPassword() async {
        var asked: [String?] = []
        var client = ConversationClient.fixture()
        client.rejoin = { _, nick, password in asked += [nick, password] }
        let model = ConversationModel(chat: room, client: client, header: roomHeader)
        await model.rejoin(password: "secret")
        await model.rejoin(nick: "me_")
        #expect(asked == [nil, "secret", "me_", nil])
    }
}

/// A value the client's closures change and the test reads.
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
struct ConversationModelEdgeTests {
    @Test func theWordsGoOutAsADraftWhenTheScreenGoes() async {
        let saved = Box<[String]>([])
        var client = ConversationClient.fixture()
        client.saveDraft = { _, text in saved.value.append(text) }
        let model = ConversationModel(chat: chat, client: client)
        let running = Task { await model.run() }
        defer { running.cancel() }
        while model.window.messages.isEmpty { await Task.yield() }
        model.textChanged("see you at")
        model.close()
        for _ in 0..<100 where saved.value.isEmpty { await Task.yield() }
        #expect(saved.value == ["see you at"])
    }

    @Test func aMessageThatComesWhileTheFirstPageLoadsIsShown() async {
        let (events, live) = AsyncStream.makeStream(of: ConversationEvent.self)
        let page = Box<CheckedContinuation<[MessageItem], Never>?>(nil)
        var client = ConversationClient.fixture()
        client.events = { _ in events }
        client.history = { _, _, _ in await withCheckedContinuation { page.value = $0 } }
        let model = ConversationModel(chat: chat, client: client)
        let running = Task { await model.run() }
        defer { running.cancel() }
        for _ in 0..<1_000 where page.value == nil { await Task.yield() }
        live.yield(.new(MessageItem(key: 2_000, ownID: "", sender: Fixtures.alice, body: "still there?")))
        for _ in 0..<1_000 where model.window.messages.isEmpty { await Task.yield() }
        #expect(model.window.messages.map(\.key) == [2_000], "shown while the page is still out")
        page.value?.resume(returning: [MessageItem(key: 1_000, ownID: "", sender: Fixtures.alice, body: "hi")])
        for _ in 0..<1_000 where model.window.messages.count < 2 { await Task.yield() }
        #expect(model.window.messages.map(\.key) == [1_000, 2_000])
        #expect(model.window.change == .reset, "the first page is a new window: the transcript goes to the bottom")
    }

    @Test func typingGoesByItselfWhenItsTimeIsUp() async throws {
        let start = Fixtures.now
        let clock = Clock(start)
        let model = ConversationModel(chat: chat, client: .fixture(), now: { clock.now })
        await model.handle(.chatState(nick: nil, state: "composing"))
        await model.handle(.chatState(nick: nil, state: "paused"))
        // Just before the three seconds are up, someone else's state makes it look again.
        clock.now = start.addingTimeInterval(2.99)
        await model.handle(.chatState(nick: "x", state: "gone"))
        #expect(model.typing == [""])
        clock.now = start.addingTimeInterval(4)
        for _ in 0..<200 where !model.typing.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.typing.isEmpty)
    }

    @Test func aLinksPreviewIsFetchedOnceWhenAsked() async throws {
        let fetched = Box<[URL]>([])
        var client = ConversationClient.fixture()
        client.attachesLinkPreviews = { true }
        client.previewLink = { _, url in
            fetched.value.append(url)
            return LinkPreview(url: url, title: "Example")
        }
        let model = ConversationModel(chat: chat, client: client)
        await model.showPreview()
        #expect(fetched.value.isEmpty, "no link, nothing to fetch")
        model.textChanged("look https://example.org")
        await model.showPreview()
        await model.showPreview()
        #expect(model.linkPreview?.title == "Example")
        #expect(fetched.value == [try #require(URL(string: "https://example.org"))])
        #expect(!model.isFetchingPreview)
    }

    @Test func theFilePickerIsOfferedAsTheSettingSays() {
        var client = ConversationClient.fixture()
        #expect(ConversationModel(chat: chat, client: client).filesAllowed)
        client.filesAllowed = { false }
        #expect(!ConversationModel(chat: chat, client: client).filesAllowed)
    }
}

@MainActor
private final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
