import AnotherModels
import AnotherModelsFixtures
@testable import ContactsCore
import Foundation
import Testing

private let work = "me@work.example.com"

@MainActor
struct ContactsModelTests {
    func model(_ client: ContactsClient = .fixture()) async -> ContactsModel {
        let model = ContactsModel(client: client)
        await model.reload()
        return model
    }

    @Test func oneAccountByLetterWithoutItsName() async {
        let model = await model()
        #expect(!model.showsAccounts)
        #expect(model.sections.map(\.letter) == ["A", "B", "D", "E", "F", "M"])
        #expect(model.sections.allSatisfy { $0.indexed })
        #expect(model.sections.first?.contacts.map(\.jid) == [Fixtures.alice.jid])
    }

    @Test func severalAccountsEachOpensItsOwnAndALetterIsIndexedOnce() async {
        let model = await model(.fixture(rosters: [
            AccountContacts(account: Fixtures.account, contacts: [Contact(jid: "ann@example.org", name: "Ann"), Contact(jid: "zed@example.org", name: "Zed")]),
            AccountContacts(account: work, contacts: [Contact(jid: "al@work.example.com", name: "Al")])
        ]))
        #expect(model.showsAccounts)
        #expect(model.sections.map(\.id) == ["\(Fixtures.account) A", "\(Fixtures.account) Z", "\(work) A"])
        #expect(model.sections.map(\.opensAccount) == [true, false, true])
        #expect(model.sections.map(\.indexed) == [true, true, false])
    }

    @Test func searchesNameAndAddress() async {
        let model = await model()
        model.query = "smith"
        #expect(model.sections.flatMap(\.contacts).map(\.jid) == [Fixtures.alice.jid])
        model.query = " frank@ "
        #expect(model.sections.flatMap(\.contacts).map(\.jid) == ["frank@example.org"])
        model.query = "nobody"
        #expect(model.sections.isEmpty)
        #expect(!model.isEmpty)
    }

    @Test func aContactWithoutANameGoesByAddress() async {
        let model = await model(.fixture(rosters: [AccountContacts(account: Fixtures.account, contacts: [Contact(jid: "zoe@example.org", name: " ")])]))
        #expect(model.sections.map(\.letter) == ["Z"])
        #expect(model.sections.first?.contacts.first?.shownName == "zoe@example.org")
    }

    @Test func sharingOffersWhatApplies() async {
        let carol = Contact(jid: "carol@example.net", name: "Carol", subscription: .theyShare)
        let model = await model()
        // Fixtures.requests has Carol asking on the first account.
        #expect(model.sharing(carol, account: Fixtures.account) == [.share])
        #expect(model.sharing(carol, account: work).isEmpty)
        #expect(model.sharing(Contact(jid: "x@example.org", name: "", subscription: .mutual), account: Fixtures.account) == [.stop])
        #expect(model.sharing(Contact(jid: "x@example.org", name: "", subscription: .weShare), account: Fixtures.account) == [.ask, .stop])
        #expect(model.sharing(Contact(jid: "x@example.org", name: "", subscription: .none), account: Fixtures.account) == [.ask])
        #expect(model.sharing(Contact(jid: "x@example.org", name: "", subscription: .none, requested: true), account: Fixtures.account).isEmpty)
    }

    @Test func countsTheRequests() async {
        #expect(await model().requests.count == Fixtures.requests.count)
        #expect(await model(.fixture(requests: [])).requests.isEmpty)
    }

    @Test func writesShowAtOnce() async throws {
        let model = await model()
        let eve = try #require(model.sections.flatMap(\.contacts).first { $0.jid == "eve@example.org" })
        await model.setBlocked(eve, account: Fixtures.account, true)
        #expect(model.sections.flatMap(\.contacts).first { $0.jid == eve.jid }?.blocked == true)
        await model.rename(eve, account: Fixtures.account, to: "  Eve Adams ")
        #expect(model.sections.flatMap(\.contacts).first { $0.jid == eve.jid }?.name == "Eve Adams")
        await model.perform(.ask, eve, account: Fixtures.account)
        #expect(model.sections.flatMap(\.contacts).first { $0.jid == eve.jid }?.requested == true)
        await model.remove(eve, account: Fixtures.account)
        #expect(!model.sections.flatMap(\.contacts).contains { $0.jid == eve.jid })
        #expect(model.error == nil)
    }

    @Test func sharingAnswersTheRequest() async {
        let carol = Contact(jid: "carol@example.net", name: "Carol", subscription: .none)
        let model = await model(.fixture(rosters: [AccountContacts(account: Fixtures.account, contacts: [carol])]))
        await model.perform(.share, carol, account: Fixtures.account)
        #expect(!model.requests.contains { $0.jid == carol.jid })
        #expect(model.rosters.first?.contacts.first?.subscription == .weShare)
    }

    @Test func aRefusalIsSaidAndChangesNothing() async {
        let ghost = Contact(jid: "ghost@nowhere.invalid", name: "Ghost")
        let model = await model(.fixture(rosters: [AccountContacts(account: Fixtures.account, contacts: [ghost])]))
        await model.remove(ghost, account: Fixtures.account)
        #expect(model.error == "Remote server not found")
        #expect(model.rosters.first?.contacts == [ghost])
    }

    @Test func followsChanges() async throws {
        let client = ContactsClient.fixture()
        let model = ContactsModel(client: client)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        while !model.isLoaded { await Task.yield() }
        // A write elsewhere (another device) ticks the stream; the tab reads again.
        try await client.setBlocked(ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), true)
        for _ in 0..<100 where model.rosters.first?.contacts.first?.blocked != true { await Task.yield() }
        #expect(model.rosters.first?.contacts.first?.blocked == true)
    }

    @Test func aGroupNarrowsTheListAndItsWriteIsTidied() async {
        var ann = Contact(jid: "ann@example.org", name: "Ann")
        ann.groups = ["Work", "Hike"]
        var client = ContactsClient.fixture(rosters: [AccountContacts(account: Fixtures.account, contacts: [ann, Contact(jid: "zed@example.org", name: "Zed")])])
        var written: [String]?
        client.setGroups = { _, groups in written = groups }
        let model = await model(client)
        #expect(model.groupNames == ["Hike", "Work"])
        model.group = "Work"
        #expect(model.sections.flatMap(\.contacts).map(\.jid) == ["ann@example.org"])
        await model.setGroups(ann, account: Fixtures.account, ["Hike", " Family ", "", "Hike"])
        #expect(written == ["Family", "Hike"])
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
struct ContactsEdgeTests {
    @Test func theAccountsAreTheRostersInTheirOrder() async {
        let model = ContactsModel(client: .fixture(rosters: [
            AccountContacts(account: work, contacts: []), AccountContacts(account: Fixtures.account, contacts: [])
        ]))
        await model.reload()
        #expect(model.accounts == [work, Fixtures.account])
        #expect(model.isEmpty)
    }

    @Test func rostersThatCannotBeReadAreSaidAndACancelledReadIsNot() async {
        let failure = Box<any Error>(CancellationError())
        var client = ContactsClient.fixture()
        client.contacts = { throw failure.value }
        let model = ContactsModel(client: client)
        await model.reload()
        #expect(!model.isLoaded && model.error == nil)
        failure.value = Refusal()
        await model.reload()
        #expect(model.error == "refused")
        #expect(model.isLoaded)
        #expect(model.requests.count == Fixtures.requests.count, "the requests are read all the same")
    }

    @Test func aPictureIsFetchedAgainForTheContactsAccount() async {
        let log = Log()
        var client = ContactsClient.fixture()
        client.refreshAvatar = { chat in log.calls.append("\(chat.account) \(chat.jid)") }
        let model = ContactsModel(client: client)
        await model.refreshAvatar(Contact(jid: "ann@example.org", name: "Ann"), account: work)
        #expect(log.calls == ["\(work) ann@example.org"])
    }

    @Test func aCancelledWriteSaysNothingAndReadsNothing() async {
        let reads = Box(0)
        var client = ContactsClient.fixture()
        let contacts = client.contacts
        client.contacts = {
            reads.value += 1
            return try await contacts()
        }
        client.remove = { _ in throw CancellationError() }
        let model = ContactsModel(client: client)
        await model.remove(Contact(jid: "ann@example.org", name: "Ann"), account: Fixtures.account)
        #expect(model.error == nil)
        #expect(reads.value == 0)
    }
}

/// A value the client's closures change and the test reads.
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
