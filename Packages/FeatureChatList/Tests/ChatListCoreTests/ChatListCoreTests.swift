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

private struct Refusal: LocalizedError {
    var errorDescription: String? { "refused" }
}

/// A value the client's closures change and the test reads.
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
struct ChatListActionsTests {
    private func row(_ title: String, in model: ChatListModel) throws -> ChatSummary {
        try #require(model.allChats.first { $0.title == title } ?? model.invitations.first { $0.title == title })
    }

    private func eventually(_ done: () -> Bool) async {
        for _ in 0..<1000 where !done() { await Task.yield() }
    }

    @Test func everyActionGoesToTheClientAndItsChangeComesBackOnTheWatch() async throws {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        let watching = Task { await model.watch() }
        defer { watching.cancel() }
        await eventually { model.isLoaded }

        let bob = try row("bob", in: model)
        await model.markRead(bob)
        await eventually { model.chat(bob.id)?.unread == 0 }
        #expect(model.chat(bob.id)?.unread == 0)

        await model.setPinned(bob, true)
        await eventually { model.chat(bob.id)?.pinned ?? 0 > 0 }
        #expect(model.sections.first?.chats.prefix(3).contains { $0.id == bob.id } == true, "pinned rows come first")

        // Up past the pin before it, then back down; the first goes no higher, the last no lower.
        let pinned = { model.sections.first?.chats.filter { $0.pinned > 0 && !$0.isSelf }.map(\.id) ?? [] }
        let before = pinned()
        let moved = try #require(model.chat(bob.id))
        let index = try #require(before.firstIndex(of: bob.id))
        #expect(index > 0, "the fixture pins others before")
        await model.movePinned(moved, -1)
        await eventually { pinned().firstIndex(of: bob.id) == index - 1 }
        #expect(pinned().firstIndex(of: bob.id) == index - 1)
        let first = try #require(model.chat(pinned()[0]))
        #expect(model.pinnedNeighbour(of: first, -1) == nil)
        let last = try #require(model.chat(pinned()[pinned().count - 1]))
        #expect(model.pinnedNeighbour(of: last, 1) == nil)

        await model.mute(bob, for: .hour)
        await eventually { model.chat(bob.id)?.mute != nil }
        await model.setNotify(bob, .all)
        await eventually { model.chat(bob.id)?.mute == nil }
        #expect(model.chat(bob.id)?.mute == nil)

        await model.setBlocked(bob, true)
        await eventually { model.chat(bob.id)?.blocked == true }
        #expect(model.chat(bob.id)?.blocked == true)

        let book = try row("Book club", in: model)
        await model.accept(book)
        await eventually { model.invitations.isEmpty }
        #expect(model.chat(book.id)?.invited == false)

        await model.close(bob)
        await model.leave(book)
        await eventually { model.chat(bob.id) == nil && model.chat(book.id) == nil }
        #expect(model.chat(bob.id) == nil && model.chat(book.id) == nil)
    }

    @Test func aDeclinedInvitationGoes() async throws {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        let watching = Task { await model.watch() }
        defer { watching.cancel() }
        await eventually { model.isLoaded }
        let book = try row("Book club", in: model)
        await model.decline(book)
        await eventually { model.invitations.isEmpty }
        #expect(model.chat(book.id) == nil)
    }

    @Test func aRefusedActionIsSaid() async {
        var client = ChatListClient.fixture()
        client.acceptInvitation = { _ in throw Refusal() }
        client.declineInvitation = { _ in throw Refusal() }
        client.setBlocked = { _, _ in throw Refusal() }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        let row = chat("alice@x.org")
        for action in [{ await model.accept(row) }, { await model.decline(row) }, { await model.setBlocked(row, true) }] as [@MainActor () async -> Void] {
            model.error = nil
            await action()
            #expect(model.error == "refused")
        }
    }

    @Test func aChatIsCalledByItsRowThenTheRosterThenItsAddress() async {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        await model.load()
        let alice = ChatID(account: Fixtures.account, jid: "alice.smith@example.org")
        #expect(model.title(of: alice) == "Alice Smith")
        let walker = ChatID(account: Fixtures.account, jid: "walker@example.org")
        #expect(model.title(of: walker) == "walker", "the roster is not read yet")
        model.query = "walker"
        await model.search(debounce: .zero)
        #expect(model.title(of: walker) == "Walker Texas")
        #expect(model.title(of: ChatID(account: me, jid: "x.org")) == "x.org")
    }

    @Test func aRosterNameLeftEmptyFallsBackToTheAddress() async {
        var client = ChatListClient.fixture()
        client.roster = { [ContactHit(id: ChatID(account: Fixtures.account, jid: "nameless@example.org"), name: "")] }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        model.query = "nameless"
        await model.search(debounce: .zero)
        #expect(model.title(of: ChatID(account: Fixtures.account, jid: "nameless@example.org")) == "nameless")
    }

    @Test func aReloadReadsTheRosterAgain() async {
        let reads = Box(0)
        var client = ChatListClient.fixture()
        client.roster = {
            reads.value += 1
            return []
        }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        await model.load()
        model.query = "a"
        await model.search(debounce: .zero)
        await model.search(debounce: .zero)
        #expect(reads.value == 1, "once a list")
        await model.apply(.reload(account: Fixtures.account))
        await model.search(debounce: .zero)
        #expect(reads.value == 2)
    }

    @Test func everyChatATagMayChooseIsListedByTitleWithoutInvitations() async {
        let model = ChatListModel(client: .fixture(), now: { Fixtures.now })
        await model.load()
        let titles = model.allChats.map(\.title)
        #expect(!titles.contains("Book club"))
        #expect(titles.first == "Alice Smith" && titles.last == "Zoe")
        #expect(model.sections.map(\.id) == [Fixtures.account], "a section is known by its account")
    }

    @Test func aSavedTagIsReadBackAndARefusalIsSaid() async {
        let store = TagStore(tags: [])
        let refuses = Box(false)
        var client = ChatListClient.fixture()
        client.tags = { store.tags }
        client.saveTag = { tag in
            if refuses.value { throw Refusal() }
            store.tags.append(ChatTag(id: "t\(store.tags.count + 1)", name: tag.name, filter: tag.filter))
        }
        client.removeTag = { _ in throw Refusal() }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        await model.save(ChatTag(name: "Friends"))
        #expect(model.tags.map(\.id) == ["t1"])
        refuses.value = true
        await model.save(ChatTag(name: "Work"))
        #expect(model.error == "refused")
        model.error = nil
        await model.remove(model.tags[0])
        #expect(model.error == "refused")
        #expect(model.tags.count == 1)
    }

    @Test func requestsAreReadAgainOnEveryChange() async {
        let requests = Box<[ContactRequest]>([])
        let ticks = AsyncStream.makeStream(of: Void.self)
        var client = ChatListClient.fixture()
        client.requests = { requests.value }
        client.requestChanges = { ticks.stream }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        let watching = Task { await model.watchRequests() }
        defer { watching.cancel() }
        requests.value = Fixtures.requests
        ticks.continuation.yield()
        await eventually { !model.requests.isEmpty }
        #expect(model.requests == Fixtures.requests)
    }

    @Test func aFailedMessageSearchIsSaidButACancelledOneIsNot() async {
        let failure = Box<any Error>(Refusal())
        var client = ChatListClient.fixture()
        client.searchMessages = { _, _, cursor in
            if cursor != nil { throw failure.value }
            return MessageHitPage(hits: [], next: .init(key: 1, chat: "alice@example.org"))
        }
        let model = ChatListModel(client: client, now: { Fixtures.now })
        await model.load()
        model.query = "the"
        await model.search(debounce: .zero)
        #expect(model.hasMoreMessages && !model.messageSearchFailed)
        await model.loadMoreMessages()
        #expect(model.messageSearchFailed)

        client.searchMessages = { _, _, _ in throw failure.value }
        let first = ChatListModel(client: client, now: { Fixtures.now })
        await first.load()
        first.query = "the"
        await first.search(debounce: .zero)
        #expect(first.messageSearchFailed)
        failure.value = CancellationError()
        await first.search(debounce: .zero)
        #expect(!first.messageSearchFailed)
    }

    @Test func aTypingIndicatorGoesByItselfWhenItsTimeIsUp() async throws {
        let clock = Box(Fixtures.now)
        let alice = chat("alice@x.org", minutesAgo: 10)
        let other = chat("bob@x.org", minutesAgo: 10)
        var client = ChatListClient.fixture()
        client.load = { [alice, other] }
        let model = ChatListModel(client: client, now: { clock.value })
        await model.load()
        await model.apply(.chatState(alice.id, nick: nil, state: "composing"))
        await model.apply(.chatState(alice.id, nick: nil, state: "paused"))
        // Just before the three seconds are up, something else makes the list look again.
        clock.value = Fixtures.now.addingTimeInterval(2.99)
        await model.apply(.messageFrom(other.id, nick: nil))
        #expect(model.line(for: alice) == .typing([""]))
        clock.value = Fixtures.now.addingTimeInterval(4)
        let gone = ChatListModel.Line.message(MessagePreview(text: "hi from alice@x.org"))
        for _ in 0..<200 where model.line(for: alice) != gone {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.line(for: alice) == gone)
    }
}

@MainActor
private final class TagStore {
    var tags: [ChatTag]
    init(tags: [ChatTag]) { self.tags = tags }
}
