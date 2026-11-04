import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import SettingsCore
import Testing

private struct Refusal: LocalizedError {
    var errorDescription: String? { "not allowed" }
}

@MainActor
struct AccountModelTests {
    private func model(_ jid: String = Fixtures.account, _ change: (inout AccountsClient) -> Void = { _ in }) async -> AccountModel {
        var client = AccountsClient.fixture()
        change(&client)
        let model = AccountModel(jid: jid, client: client)
        await model.load()
        return model
    }

    @Test func aReloadKeepsWhatIsBeingTyped() async {
        let model = await model()
        #expect(model.nicknameDraft == "Me")
        model.nicknameDraft = "Me, typing"
        await model.load()
        #expect(model.nicknameDraft == "Me, typing")
        #expect(model.isNicknameChanged)

        await model.saveNickname()
        #expect(model.details?.account.name == "Me, typing")
        #expect(!model.isNicknameChanged)
    }

    @Test func aStatusIsChangedOnceItsWordsDifferFromWhatIsSaved() async {
        let model = await model()
        #expect(!model.isStatusChanged)
        model.statusDraft += "  "
        #expect(!model.isStatusChanged, "spaces around are no change")
        model.statusDraft = "Out walking"
        #expect(model.isStatusChanged)
        await model.saveStatus()
        #expect(!model.isStatusChanged)
    }

    @Test func whatNeedsTheServerWaitsForTheConnection() async {
        // The second fixture account is reconnecting.
        let model = await model("me@work.example.com")
        #expect(model.details?.isOnline == false)
        await model.saveNickname()
        #expect(model.error == AccountModel.offline)

        model.error = nil
        model.statusDraft = "Away"
        await model.saveStatus()
        #expect(model.error == nil, "a status goes out at the next connect")
        #expect(model.details?.status == "Away")
    }

    @Test func onlyWebSocketAddressesAreTaken() async {
        #expect(AccountModel.isWebsocketURL(""))
        #expect(AccountModel.isWebsocketURL("wss://example.com/xmpp-websocket"))
        #expect(AccountModel.isWebsocketURL("WS://example.com:5280/ws"))
        #expect(!AccountModel.isWebsocketURL("https://example.com/ws"))
        #expect(!AccountModel.isWebsocketURL("wss://"))
        #expect(!AccountModel.isWebsocketURL("example.com"))

        let model = await model()
        #expect(await model.setWebsocketURL("  wss://example.com/ws ") == true)
        #expect(model.details?.websocketURL == "wss://example.com/ws")
        #expect(await model.setWebsocketURL("http://x") == false)
        #expect(model.details?.websocketURL == "wss://example.com/ws")
    }

    @Test func switchingOffTheLastAccountAsksFirst() async {
        var client = AccountsClient.fixture()
        var calls: [(String, Bool)] = []
        let fixture = client.setEnabled
        client.setEnabled = { jid, on in
            calls.append((jid, on))
            try await fixture(jid, on)
        }
        let work = AccountModel(jid: "me@work.example.com", client: client)
        await work.load()
        await work.setEnabled(false)
        #expect(!work.pendingDisable)
        #expect(work.details?.enabled == false)

        let me = AccountModel(jid: Fixtures.account, client: client)
        await me.load()
        await me.setEnabled(false)
        #expect(me.pendingDisable, "the last one waits for the person")
        #expect(calls.count == 1)

        await me.confirmDisable()
        #expect(calls.last?.0 == Fixtures.account)
        #expect(me.details?.enabled == false)
    }

    @Test func aRefusalSaysWhy() async {
        let model = await model { $0.setEnabled = { _, _ in throw Refusal() } }
        await model.setEnabled(true)
        #expect(model.error == "not allowed")
        #expect(!model.isWorking)
    }

    @Test func aRemovedAccountIsGone() async {
        let model = await model()
        await model.remove()
        #expect(model.isGone)
    }
}

@MainActor
struct BlockedModelTests {
    @Test func unblockingTakesTheAddressesOff() async {
        let model = BlockedModel(jid: Fixtures.account, client: .fixture())
        await model.load()
        #expect(model.state == .loaded(["spam@example.net", "troll@example.org"]))
        await model.unblock(["spam@example.net"])
        #expect(model.state == .loaded(["troll@example.org"]))
        await model.unblock(nil)
        #expect(model.state == .loaded([]))
    }

    @Test func aServerThatCannotBlockSaysSo() async {
        var client = AccountsClient.fixture()
        client.blocked = { _ in nil }
        let model = BlockedModel(jid: Fixtures.account, client: client)
        await model.load()
        #expect(model.state == .unsupported)
    }
}

/// What the client was asked, for the actions that only pass through.
@MainActor
private final class Calls {
    var made: [String] = []
}

/// Yields until `done` holds, or fails after a while.
@MainActor
private func eventually(_ done: () -> Bool) async {
    for _ in 0..<1000 where !done() { await Task.yield() }
    #expect(done())
}

@MainActor
struct AccountsListModelTests {
    @Test func theListIsLoadedAndFollowsChanges() async {
        let client = AccountsClient.fixture()
        let model = AccountsListModel(client: client)
        let watching = Task { await model.watch() }
        await eventually { model.accounts.count == Fixtures.accounts.count }

        try? await client.setNickname(Fixtures.account, "Renamed")
        await eventually { model.accounts.first?.name == "Renamed" }
        watching.cancel()
    }

    @Test func aFailedListSaysWhyAndACancelSaysNothing() async {
        var client = AccountsClient.fixture()
        client.list = { throw Refusal() }
        let model = AccountsListModel(client: client)
        await model.load()
        #expect(model.error == "not allowed")

        client.list = { throw CancellationError() }
        let cancelled = AccountsListModel(client: client)
        await cancelled.load()
        #expect(cancelled.error == nil)
    }
}

@MainActor
struct AccountModelPassThroughTests {
    @Test func theActionsReachTheClientAndThePageIsReadAgain() async {
        let calls = Calls()
        var client = AccountsClient.fixture()
        client.setPassword = { _, password, atServer in calls.made.append("password \(password) \(atServer)") }
        client.publishAvatar = { _, data in calls.made.append("avatar \(data.count)") }
        client.clearAvatar = { _ in calls.made.append("no avatar") }
        client.clearHistory = { _ in calls.made.append("history") }
        let model = AccountModel(jid: Fixtures.account, client: client)
        await model.load()

        await model.setPassword("secret", atServer: true)
        await model.publishAvatar(Data([1, 2, 3]))
        await model.clearAvatar()
        await model.clearHistory()
        #expect(calls.made == ["password secret true", "avatar 3", "no avatar", "history"])
        #expect(model.error == nil)
    }

    @Test func deletingFromTheServerLeavesThePageGone() async {
        let model = AccountModel(jid: Fixtures.account, client: .fixture())
        await model.load()
        await model.deleteFromServer()
        #expect(model.isGone)
    }

    @Test func thePageFollowsChangesAndSaysWhyItCannotLoad() async {
        var client = AccountsClient.fixture()
        let model = AccountModel(jid: Fixtures.account, client: client)
        let watching = Task { await model.watch() }
        await eventually { model.details != nil }
        try? await client.setNickname(Fixtures.account, "Elsewhere")
        await eventually { model.details?.account.name == "Elsewhere" }
        watching.cancel()

        client.details = { _ in throw Refusal() }
        let failing = AccountModel(jid: Fixtures.account, client: client)
        await failing.load()
        #expect(failing.error == "not allowed")
    }
}

@MainActor
struct BlockedModelFailureTests {
    @Test func failuresToReadOrUnblockSayWhy() async {
        var client = AccountsClient.fixture()
        client.unblock = { _, _ in throw Refusal() }
        let model = BlockedModel(jid: Fixtures.account, client: client)
        await model.load()
        await model.unblock(nil)
        #expect(model.error == "not allowed")
        #expect(model.state == .loaded(["spam@example.net", "troll@example.org"]), "the list stays as it was")

        client.blocked = { _ in throw Refusal() }
        let unreadable = BlockedModel(jid: Fixtures.account, client: client)
        await unreadable.load()
        #expect(unreadable.error == "not allowed")
        #expect(unreadable.state == .loading)
    }
}
