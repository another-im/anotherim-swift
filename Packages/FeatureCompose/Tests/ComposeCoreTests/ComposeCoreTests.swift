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

    @Test func aScannedInvitationIsFollowedAndAContactLinkFillsTheFields() async {
        let model = AddContactModel(client: .fixture(), account: Fixtures.account)
        #expect(await model.use("xmpp:carol@example.org?roster;preauth=t0k") == ChatID(account: Fixtures.account, jid: "carol@example.org"))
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
