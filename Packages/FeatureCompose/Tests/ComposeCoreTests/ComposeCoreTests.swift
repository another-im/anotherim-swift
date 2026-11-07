import AnotherModels
import AnotherModelsFixtures
@testable import ComposeCore
import Foundation
import Testing

struct AddressTests {
    @Test func aPersonAsTyped() {
        #expect(Address.person("  Alice@Example.ORG ") == "alice@example.org")
        #expect(Address.person("xmpp:bob@example.org?message") == "bob@example.org")
        #expect(Address.person("carol@example.org/phone") == "carol@example.org")
        #expect(Address.person("дима@пример.рф") == "дима@пример.рф")
        for bad in ["", "alice", "@example.org", "alice@", "a b@example.org", "alice@exa mple.org", "a@b@c", "alice@example..org", "alice@-x.org"] {
            #expect(Address.person(bad) == nil, "\(bad)")
        }
    }

    @Test func aRoomAsTypedOrLinked() {
        #expect(Address.room("Team@conference.example.org")?.room == "team@conference.example.org")
        #expect(Address.room("team@conference.example.org?join")?.room == "team@conference.example.org")
        let linked = Address.room("xmpp:team@conference.example.org?join;password=s%20cret")
        #expect(linked?.room == "team@conference.example.org")
        #expect(linked?.password == "s cret")
        #expect(Address.room("xmpp://me@example.org/team@conference.example.org?join")?.room == "team@conference.example.org")
        #expect(Address.room("xmpp:alice@example.org?message") == nil, "another action names no room")
        #expect(Address.room("conference.example.org") == nil)
    }

    @Test func lettersInOrderWithTheRestLast() {
        let names = ["bob", "Alice", "#hash", "Ålesund", "anna", "42", "Дима", "Zoe"]
        let sections = LetterSection.sections(names) { $0 }
        // Which script comes first is the locale's to say.
        let letters = sections.map(\.letter)
        #expect(Set(letters) == ["A", "B", "Z", "Д", "#"])
        #expect(letters.filter { $0 != "Д" } == ["A", "B", "Z", "#"])
        #expect(Set(sections.first { $0.letter == "A" }?.items ?? []) == ["Alice", "Ålesund", "anna"])
        #expect(Set(sections.last?.items ?? []) == ["#hash", "42"])
    }
}

@MainActor
struct NewChatTests {
    @Test func contactsByLetterSearchAndAnAddress() async {
        let model = NewChatModel(client: .fixture())
        await model.load()
        #expect(model.showsAccounts)
        #expect(model.account == Fixtures.account)
        #expect(model.sections.map(\.letter) == ["A", "B", "D", "E", "F", "M"])

        model.query = "smith"
        #expect(model.sections.flatMap(\.items).map(\.jid) == ["alice@example.org"])
        #expect(model.addressOffer == nil)

        model.query = "Alice@example.org"
        #expect(model.addressOffer == nil, "a contact already")
        model.query = "new@example.net"
        #expect(model.sections.isEmpty)
        #expect(model.addressOffer == "new@example.net")
        #expect(model.chat(with: "new@example.net") == ChatID(account: Fixtures.account, jid: "new@example.net"))
    }
}

@MainActor
struct AddContactTests {
    @Test func lookedUpThenAddedUnderTheirName() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account)
        #expect(!model.canSave)
        model.address = "Bob@example.org"
        await model.lookUp()
        #expect(model.check == .found("bob"))
        #expect(model.canSave)
        #expect(await model.save() == ChatID(account: Fixtures.account, jid: "bob@example.org"))
    }

    @Test func noServerNoAdding() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account)
        model.address = "who@nowhere.invalid"
        await model.lookUp()
        #expect(model.check == .failed("Remote server not found"))
        #expect(!model.canSave)
        model.address = "who@example.org"
        #expect(model.check == .none, "a new address is looked up anew")
    }

    /// Accepted, an invitation makes us mutual contacts at once: a scanned
    /// one waits for Add as a link does (#26), and Cancel accepts nothing.
    @Test func aScannedInvitationWaitsForAddAndAContactLinkFillsTheFields() async throws {
        var client = ComposeClient.fixture()
        let accepted = Box(0)
        let accept = client.acceptInvite
        client.acceptInvite = { account, uri in accepted.value += 1; return try await accept(account, uri) }
        let model = AddContactModel(client: client, account: Fixtures.account)
        let uri = "xmpp:carol@example.org?roster;preauth=t0k"
        #expect(await model.use(uri) == nil)
        #expect(model.invitation == Invitation(account: Fixtures.account, inviter: "carol@example.org", uri: uri))
        #expect(accepted.value == 0, "nothing accepted before Add")
        model.invitation = nil
        #expect(accepted.value == 0, "Cancel accepts nothing")

        _ = await model.use(uri)
        #expect(await model.accept(try #require(model.invitation)) == ChatID(account: Fixtures.account, jid: "carol@example.org"))
        #expect(accepted.value == 1)
        #expect(model.invitation == nil)

        #expect(await model.use("xmpp:dan@example.org?roster;name=Dan") == nil)
        #expect(model.address == "dan@example.org" && model.name == "Dan")
    }

    @Test func textThatIsNoAddressIsAskedOfTheGateways() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account)
        model.address = "@alice:matrix.org"
        #expect(!model.canSave)
        await model.lookUp()
        #expect(model.check == .reached("Matrix"))
        #expect(model.jid == "alice%matrix.org@matrix.example.org")
        #expect(model.canSave)
        model.address = "not an address"
        #expect(model.jid == nil, "a new text drops what the gateway said")
        await model.lookUp()
        if case .failed = model.check {} else { Issue.record("no gateway reaches it") }
    }

    @Test func oneselfOpensTheSelfChat() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account, address: Fixtures.account)
        #expect(await model.save() == ChatID(account: Fixtures.account, jid: Fixtures.account))
    }
}

@MainActor
struct JoinGroupTests {
    @Test func aLinksPasswordTheDirectoryAndTheJoin() async {
        let model = JoinGroupModel(client: .fixture(), account: Fixtures.account, address: "xmpp:lobby@conference.example.org?join;password=pw")
        await model.start()
        #expect(model.password == "pw")
        #expect(model.needsPassword)
        #expect(model.nick == "Me")
        #expect(model.service == "conference.example.org")

        await model.browse()
        #expect(model.rooms?.count == 3)
        model.pick(Fixtures.listedRooms[0])
        await model.lookUp()
        #expect(model.preview?.name == "Hiking club")
        #expect(await model.join() == ChatID(account: Fixtures.account, jid: "hiking@conference.example.org"))

        model.address = "taken@conference.example.org"
        #expect(model.preview == nil)
        #expect(await model.join() == nil)
        #expect(model.error == "Membership is required to enter this room")
    }
}

@MainActor
struct NewGroupTests {
    @Test func membersThenTheNameAndAChannelsAddress() async throws {
        let model = NewGroupModel(client: .fixture(), account: Fixtures.account)
        await model.load()
        #expect(!model.sections.flatMap(\.items).contains { $0.blocked }, "blocked people are not offered")
        let alice = try #require(model.contacts.first { $0.jid == "alice@example.org" })
        let bob = try #require(model.contacts.first { $0.jid == "bob@example.org" })
        model.toggle(bob)
        model.toggle(alice)
        model.toggle(bob)
        #expect(model.chosen.map(\.jid) == ["alice@example.org"])

        #expect(!model.canCreate)
        model.name = "Weekend"
        #expect(model.canCreate)
        model.kind = .publicChannel
        #expect(!model.canCreate, "a channel needs its address")
        model.localpart = "weekend walks"
        #expect(!model.canCreate)
        model.localpart = "Weekend"
        let created = await model.create()
        #expect(created?.room == "weekend@conference.example.org")
    }
}

@MainActor
struct RecipientTests {
    @Test func oneOrManySearchedAndExcluded() async {
        let alice = Recipient(id: ChatID(account: Fixtures.account, jid: "alice@example.org"), title: "Alice")
        let team = Recipient(id: ChatID(account: Fixtures.account, jid: "team@conference.example.org"), title: "Team", isRoom: true)
        let here = Recipient(id: ChatID(account: Fixtures.account, jid: "here@example.org"), title: "Here")

        let many = RecipientPickerModel(recipients: [alice, team, here], excluded: [here.id])
        #expect(many.recipients == [alice, team])
        many.toggle(alice)
        many.toggle(team)
        #expect(many.selected == [alice.id, team.id])
        many.query = "conference"
        #expect(many.shown == [team])

        let one = RecipientPickerModel(recipients: [alice, team], multiple: false)
        one.toggle(alice)
        one.toggle(team)
        #expect(one.selected == [team.id])

        let loaded = RecipientPickerModel()
        await loaded.load(from: .fixture(), account: Fixtures.account)
        #expect(loaded.recipients.contains { $0.id.jid == "frank@example.org" }, "a contact with no chat")
        #expect(!loaded.recipients.contains { $0.title == "Book club" }, "no invitations")
    }
}

@MainActor
struct ContactRequestTests {
    @Test func answeredRequestsGo() async throws {
        let model = ContactRequestsModel(client: .fixture())
        await model.load()
        #expect(model.requests.count == 2)
        let first = try #require(model.requests.first)
        await model.answer(first, accept: true)
        await model.load()
        #expect(model.requests.map(\.jid) == ["stranger@example.com"])
    }
}

private struct Refusal: LocalizedError {
    var errorDescription: String? { "refused" }
}

/// What a client failing, or a second account, does to each screen.
@MainActor
struct ComposeFailureTests {
    @Test func aFailedLoadIsSaidAndTheListStillCountsAsRead() async {
        var client = ComposeClient.fixture()
        client.accounts = { throw Refusal() }
        let model = NewChatModel(client: client)
        await model.load()
        #expect(model.error == "refused")
        #expect(model.isLoaded)
    }

    @Test func anotherAccountReadsItsOwnContacts() async {
        let asked = Box<[String]>([])
        var client = ComposeClient.fixture()
        client.contacts = { account in
            asked.value.append(account)
            if account == "me@work.example.com" { throw Refusal() }
            return Fixtures.contacts
        }
        let model = NewChatModel(client: client)
        await model.load()
        await model.choose(account: Fixtures.account)
        #expect(asked.value == [Fixtures.account], "the chosen one is not read again")
        await model.choose(account: "me@work.example.com")
        #expect(model.account == "me@work.example.com")
        #expect(model.contacts.isEmpty, "the first account's contacts are gone")
        #expect(model.error == "refused")
    }

    @Test func aCancelledLookupLeavesNoCheckBehind() async {
        var client = ComposeClient.fixture()
        client.lookup = { _, _ in throw CancellationError() }
        client.resolve = { _, _ in throw CancellationError() }
        let model = AddContactModel(client: client, account: Fixtures.account, address: "bob@example.org")
        await model.lookUp()
        #expect(model.check == .none)
        model.address = "@alice:matrix.org"
        await model.lookUp()
        #expect(model.check == .none)
    }

    @Test func aCodeThatIsNoLinkIsTakenAsTheAddress() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account)
        #expect(await model.use("dan@example.org") == nil)
        #expect(model.address == "dan@example.org")
    }

    @Test func aRefusedInvitationIsSaid() async throws {
        var client = ComposeClient.fixture()
        client.acceptInvite = { _, _ in throw Refusal() }
        let model = AddContactModel(client: client, account: Fixtures.account)
        _ = await model.use("xmpp:carol@example.org?roster;preauth=t0k")
        #expect(await model.accept(try #require(model.invitation)) == nil)
        #expect(model.error == "refused")
        #expect(!model.isSaving)
    }

    @Test func aRefusedAddIsSaid() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account, address: "who@nowhere.invalid")
        #expect(await model.save() == nil)
        #expect(model.error == "Remote server not found")
    }

    @Test func aServiceThatDoesNotAnswerListsNoRooms() async {
        let model = JoinGroupModel(client: .fixture(), account: Fixtures.account)
        model.service = "conference.nowhere.invalid"
        await model.browse()
        #expect(model.rooms == nil)
        #expect(model.browseError == "Remote server not found")
        #expect(!model.isBrowsing)
    }

    @Test func aGroupThatCannotBeMadeIsSaid() async {
        var client = ComposeClient.fixture()
        client.contacts = { _ in throw Refusal() }
        client.createGroup = { _ in throw Refusal() }
        let model = NewGroupModel(client: client, account: Fixtures.account)
        await model.load()
        #expect(model.error == "refused")
        #expect(model.nick == "Me", "the nick is read all the same")
        model.name = "Weekend"
        model.error = nil
        #expect(await model.create() == nil)
        #expect(model.error == "refused")
    }

    @Test func aMembersSelectionIsAsked() async throws {
        let model = NewGroupModel(client: .fixture(), account: Fixtures.account)
        await model.load()
        let alice = try #require(model.contacts.first { $0.jid == "alice@example.org" })
        #expect(!model.isSelected(alice))
        model.toggle(alice)
        #expect(model.isSelected(alice))
    }

    @Test func aSecondTapTakesARecipientOut() {
        let alice = Recipient(id: ChatID(account: Fixtures.account, jid: "alice@example.org"), title: "Alice")
        let model = RecipientPickerModel(recipients: [alice])
        model.toggle(alice)
        #expect(model.isSelected(alice))
        model.toggle(alice)
        #expect(!model.isSelected(alice))
    }

    @Test func recipientsThatCannotBeReadAreSaid() async {
        var client = ComposeClient.fixture()
        client.recipients = { _ in throw Refusal() }
        let model = RecipientPickerModel()
        await model.load(from: client, account: Fixtures.account)
        #expect(model.error == "refused")
    }
}

@MainActor
struct FindPeopleTests {
    @Test func theDirectoriesAreAskedWithTheTrimmedText() async {
        let asked = Box<[String]>([])
        var client = ComposeClient.fixture()
        client.findPeople = { _, text in
            asked.value.append(text)
            return [PersonHit(jid: "ann@example.org", name: "Ann")]
        }
        let model = FindPeopleModel(client: client, account: Fixtures.account)
        model.query = "  "
        await model.search()
        #expect(asked.value.isEmpty && !model.searched, "nothing to ask")
        model.query = " Ann "
        await model.search()
        #expect(asked.value == ["Ann"])
        #expect(model.hits.map(\.jid) == ["ann@example.org"])
        #expect(model.searched && !model.isSearching)
    }

    @Test func aRefusalDropsTheHitsBefore() async {
        let fails = Box(false)
        var client = ComposeClient.fixture()
        client.findPeople = { _, _ in
            if fails.value { throw Refusal() }
            return [PersonHit(jid: "ann@example.org", name: "Ann")]
        }
        let model = FindPeopleModel(client: client, account: Fixtures.account)
        model.query = "Ann"
        await model.search()
        fails.value = true
        await model.search()
        #expect(model.hits.isEmpty)
        #expect(model.error == "refused")
        fails.value = false
        await model.search()
        #expect(model.error == nil)
    }
}

@MainActor
struct ContactRequestWatchTests {
    @Test func requestsAreReadAgainOnEveryChangeUntilCancelled() async {
        let model = ContactRequestsModel(client: .fixture())
        let watching = Task { await model.watch() }
        while model.requests.count != 2 { await Task.yield() }
        await model.watch()
        #expect(model.requests.count == 2, "a second watch returns at once")
        // Taken out of the list here, then read again on the client's tick.
        await model.answer(model.requests[0], accept: false)
        for _ in 0..<100 { await Task.yield() }
        #expect(model.requests.map(\.jid) == ["stranger@example.com"])
        watching.cancel()
        await watching.value
    }

    @Test func accountsAreShownWhenRequestsComeToMoreThanOne() async {
        var client = ComposeClient.fixture()
        client.requests = { Fixtures.requests + [ContactRequest(account: "me@work.example.com", jid: "x@example.net")] }
        let model = ContactRequestsModel(client: client)
        await model.load()
        #expect(model.showsAccounts)
        let one = ContactRequestsModel(client: .fixture())
        await one.load()
        #expect(!one.showsAccounts)
    }
}

/// A value the client's closures change and the test reads.
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
