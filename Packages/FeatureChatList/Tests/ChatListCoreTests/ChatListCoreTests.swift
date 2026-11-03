import AnotherModels
import AnotherModelsFixtures
@testable import ChatListCore
import Foundation
import Testing

private let me = "me@example.org"
private func chat(_ jid: String, account: String = me, minutesAgo: Double? = nil, pinned: Int = 0, room: Bool = false, unread: Int = 0, isSelf: Bool = false) -> ChatSummary {
    ChatSummary(
        id: ChatID(account: account, jid: jid), title: jid, isRoom: room,
        last: MessagePreview(text: "hi from \(jid)"),
        date: minutesAgo.map { Fixtures.now.addingTimeInterval(-$0 * 60) },
        unread: unread, pinned: pinned, isSelf: isSelf
    )
}

struct OrderTests {
    @Test func pinnedFirstByPlaceThenTheLatest() {
        let rows = [
            chat("old", minutesAgo: 90),
            chat("pin2", minutesAgo: 1000, pinned: 2),
            chat("new", minutesAgo: 1),
            chat("pin1", minutesAgo: 2000, pinned: 1),
            chat("self", minutesAgo: 3000, pinned: 3, isSelf: true)
        ]
        #expect(ChatListModel.ordered(rows).map(\.id.jid) == ["self", "pin1", "pin2", "new", "old"])
    }
}

@MainActor
struct ChatListModelTests {
    private func model(_ rows: [ChatSummary]) async -> ChatListModel {
        var client = ChatListClient.fixture()
        client.load = { rows }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        await model.load()
        return model
    }

    @Test func aTagNarrowsTheListAndOneGoneLeavesAll() async {
        var client = ChatListClient.fixture()
        client.load = { [chat("alice@x.org", minutesAgo: 5), chat("team@rooms.x.org", minutesAgo: 10, room: true)] }
        var filter = TagFilter()
        filter.chats = ["alice@x.org"]
        let store = TagStore(tags: [ChatTag(id: "t1", name: "Friends", filter: filter)])
        client.tags = { store.tags }
        client.removeTag = { id in store.tags.removeAll { $0.id == id } }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        await model.load()
        let watching = Task { await model.watchTags() }
        defer { watching.cancel() }
        while model.tags.isEmpty { await Task.yield() }
        model.filter = .tag("t1")
        #expect(model.sections.flatMap(\.chats).map(\.id.jid) == ["alice@x.org"])
        await model.remove(model.tags[0])
        #expect(model.filter == .all)
    }

    @Test func sectionsPerAccountFiltersAndSearch() async {
        let model = await model([
            chat("alice@x.org", minutesAgo: 5, unread: 2),
            chat("team@rooms.x.org", minutesAgo: 10, room: true),
            chat("bob@y.org", account: "work@y.org", minutesAgo: 1)
        ])
        #expect(model.sections.map(\.account) == [me, "work@y.org"])
        #expect(model.showsAccounts)

        model.filter = .unread
        #expect(model.sections.flatMap(\.chats).map(\.id.jid) == ["alice@x.org"])
        model.filter = .groups
        #expect(model.sections.flatMap(\.chats).map(\.id.jid) == ["team@rooms.x.org"])

        model.filter = .all
        model.query = "BOB"
        #expect(model.sections.flatMap(\.chats).map(\.id.jid) == ["bob@y.org"])
        model.query = "hi from team"
        #expect(model.sections.flatMap(\.chats).map(\.id.jid) == ["team@rooms.x.org"], "the last message is searched too")
    }

    @Test func invitationsStandApartAndMutedUnreadIsNotCounted() async {
        var invited = chat("party@rooms.x.org", minutesAgo: 3, room: true)
        invited.invited = true
        var muted = chat("noisy@x.org", minutesAgo: 4, unread: 7)
        muted.mute = .forever
        let model = await model([invited, muted, chat("alice@x.org", minutesAgo: 5, unread: 2)])
        #expect(model.invitations.map(\.id.jid) == ["party@rooms.x.org"])
        #expect(!model.sections.flatMap(\.chats).contains { $0.invited })
        #expect(model.totalUnread == 2)
        #expect(!model.showsAccounts)
    }

    @Test func aDraftShowsOnlyWithNothingUnreadAndNewerThanTheLastMessage() async {
        let model = await model([])
        var row = chat("alice@x.org", minutesAgo: 10)
        row.draft = "see you\nat eight"
        row.draftDate = Fixtures.now.addingTimeInterval(-60)
        #expect(model.line(for: row) == .draft("see you"))

        row.unread = 1
        #expect(model.line(for: row) == .message(MessagePreview(text: "hi from alice@x.org")))

        row.unread = 0
        row.draftDate = Fixtures.now.addingTimeInterval(-3600)
        #expect(model.line(for: row) == .message(MessagePreview(text: "hi from alice@x.org")), "older than the last message")
    }

    @Test func typingWinsAndChangesFollow() async {
        let alice = chat("alice@x.org", minutesAgo: 10)
        let model = await model([alice])
        await model.apply(.chatState(alice.id, nick: nil, state: "composing"))
        #expect(model.line(for: alice) == .typing([""]))
        await model.apply(.messageFrom(alice.id, nick: nil))
        #expect(model.line(for: alice) == .message(MessagePreview(text: "hi from alice@x.org")))

        var read = alice
        read.unread = 0
        read.title = "Alice"
        await model.apply(.upsert(read))
        #expect(model.sections.first?.chats.first?.title == "Alice")
        await model.apply(.remove(alice.id))
        #expect(model.isEmpty)
    }

    @Test func aFailedLoadIsSaidAndARetryClearsIt() async {
        struct Refusal: LocalizedError { var errorDescription: String? { "Not connected" } }
        final class Flag: @unchecked Sendable { var fails = true }
        let flag = Flag()
        var client = ChatListClient.fixture()
        client.load = {
            if flag.fails { throw Refusal() }
            return [chat("alice@x.org", minutesAgo: 1)]
        }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        await model.load()
        #expect(model.loadError == "Not connected")
        #expect(model.error == nil, "with nothing to show, the list says it, not an alert")
        #expect(model.isLoaded && model.sections.isEmpty)

        flag.fails = false
        await model.load()
        #expect(model.loadError == nil)
        #expect(model.sections.flatMap(\.chats).count == 1)

        flag.fails = true
        await model.load()
        #expect(model.error == "Not connected", "with rows kept, an alert")
        #expect(model.sections.flatMap(\.chats).count == 1)
    }

    @Test func contactRequestsAreFollowed() async {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        let watching = Task { await model.watchRequests() }
        defer { watching.cancel() }
        while model.requests.isEmpty { await Task.yield() }
        #expect(model.requests == Fixtures.requests)
        #expect(!model.isEmpty, "a request alone is not an empty list")
    }
}

@MainActor
struct ChatListSearchTests {
    @Test func contactsAreTheRosterBeyondTheRowsAndMessagesPage() async {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        await model.load()
        model.query = "a"
        await model.search(debounce: .zero)
        let listed = Set(model.sections.flatMap(\.chats).map(\.id))
        #expect(!model.contactHits.isEmpty)
        #expect(model.contactHits.allSatisfy { !listed.contains($0.id) }, "a contact with a row is found as the row")
        #expect(model.contactHits.contains { $0.name == "Walker Texas" })

        model.query = "the"
        await model.search(debounce: .zero)
        #expect(model.messageHits.count == 2)
        #expect(model.hasMoreMessages)
        await model.loadMoreMessages()
        #expect(model.messageHits.count > 2)
        #expect(Set(model.messageHits.map(\.id)).count == model.messageHits.count)
        while model.hasMoreMessages { await model.loadMoreMessages() }
        #expect(model.messageHits.allSatisfy { $0.preview.text.localizedStandardContains("the") })

        model.query = " "
        await model.search(debounce: .zero)
        #expect(model.messageHits.isEmpty && model.contactHits.isEmpty && !model.hasMoreMessages)
    }

    @Test func aSearchOvertakenByANewerOneShowsNothing() async {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        await model.load()
        model.query = "the"
        async let first: Void = model.search(debounce: .milliseconds(50))
        model.query = ""
        await model.search(debounce: .zero)
        await first
        #expect(model.messageHits.isEmpty)
        #expect(!model.isSearchingMessages)
    }
}

struct TypingTrackerTests {
    @Test func composingHoldsAMinutePausedLingersThreeSeconds() {
        let room = ChatID(account: me, jid: "team@rooms.x.org")
        var tracker = TypingTracker()
        let start = Fixtures.now
        tracker.apply(.chatState(room, nick: "bob", state: "composing"), now: start)
        tracker.apply(.chatState(room, nick: "ann", state: "composing"), now: start)
        #expect(tracker.typing(in: room, now: start.addingTimeInterval(59)) == ["ann", "bob"])
        #expect(tracker.typing(in: room, now: start.addingTimeInterval(61)).isEmpty, "stale after a minute")

        tracker.apply(.chatState(room, nick: "bob", state: "paused"), now: start)
        #expect(tracker.typing(in: room, now: start.addingTimeInterval(2)) == ["ann", "bob"])
        #expect(tracker.typing(in: room, now: start.addingTimeInterval(4)) == ["ann"])

        tracker.apply(.chatState(room, nick: "ann", state: "gone"), now: start)
        #expect(tracker.typing(in: room, now: start.addingTimeInterval(4)).isEmpty)

        tracker.apply(.chatState(room, nick: "eve", state: "paused"), now: start)
        #expect(!tracker.typing(in: room, now: start).contains("eve"), "paused alone starts nothing")
    }
}

@MainActor
private final class TagStore {
    var tags: [ChatTag]
    init(tags: [ChatTag]) { self.tags = tags }
}
