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
            }
        }
        #expect(kinds == ["day msg", "day msg", "unread msg", "msg", "event"])
        guard case .message(let first) = rows[2].item else { return #expect(Bool(false)) }
        #expect(first.isFirst, "the divider breaks a run")
        #expect(rows.map(\.id) == messages.map(\.id), "every row is a message's")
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
    }
}

@MainActor
private final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
