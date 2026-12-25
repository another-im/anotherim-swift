import Foundation
import XCTest
@testable import AnotherIM

/// How long a background wake for a push that names no chat stays up.
@MainActor
final class PushWakeTests: XCTestCase {
    private func settle(limit: Duration = .seconds(5), isWanted: @MainActor () -> Bool = { true }, isSettled: @MainActor () async -> Bool) async -> Bool {
        await PushWake.settle(limit: limit, quiet: .milliseconds(30), step: .milliseconds(5), isWanted: isWanted, isSettled: isSettled)
    }

    func testItWaitsUntilTheAccountIsQuietForAWhile() async {
        // connected, then a catch-up starts, then it is over
        var asked = 0
        let settled = await settle {
            asked += 1
            return asked == 1 || asked > 4
        }
        XCTAssertTrue(settled)
        XCTAssertGreaterThan(asked, 5, "the first quiet moment is not enough")
    }

    func testItGivesUpWhenTheTimeRunsOut() async {
        let settled = await settle(limit: .milliseconds(40)) { false }
        XCTAssertFalse(settled)
    }

    func testAStartThatTookAllTheTimeLeavesNoWait() async {
        var asked = 0
        let settled = await settle(limit: .seconds(-1)) {
            asked += 1
            return true
        }
        XCTAssertFalse(settled)
        XCTAssertEqual(asked, 0)
    }

    func testItEndsWhenTheAppComesToTheFront() async {
        var asked = 0
        let settled = await settle(isWanted: { asked < 3 }, isSettled: {
            asked += 1
            return false
        })
        XCTAssertFalse(settled)
        XCTAssertEqual(asked, 3)
    }
}

/// a whole wake over the fake backend, the app away
extension TieredPinGateTests {
    private nonisolated static let waker = "me@example.org"
    private static let left = Date(timeIntervalSince1970: 1_700_000_000)

    private struct Woken {
        let env: AppEnvironment
        let transport: FakeTransport
        let store: TieredStore
    }

    /// an app that ios started in the background for the push: the store locked, one account, stamped when the person left
    private func wokenApp() async throws -> Woken {
        let store = TieredStore(status: "locked", split: true)
        let (env, transport) = environment(store, FakePresence())
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "account list": transport.answer(token, [.string(Self.waker)])
            case "account get": transport.answer(token, ["jid": .string(Self.waker), "enabled": true])
            default: answer?(frame)
            }
        }
        await env.bootstrap()
        await IdleReport.shared.wentAway(at: Self.left, accounts: [Self.waker], inCall: false, api: try env.api())
        addTeardownBlock { await IdleReport.shared.forget() }
        transport.clear()
        return Woken(env: env, transport: transport, store: store)
    }

    private func connect(_ transport: FakeTransport) {
        transport.emit("conn", "State", ["acc": .string(Self.waker), "state": "connected"])
    }

    func testAWakeLeavesTheLastActiveStampAsThePersonLeftIt() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let wake = Task { await env.handleSenderlessPush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        let order = transport.sentMethods
        let resumed = try XCTUnwrap(order.firstIndex(of: "conn resume"))
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "presence set_idle")), resumed)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "conn set_active")), resumed)

        connect(transport)
        let settled = await wake.value
        XCTAssertTrue(settled)
        XCTAssertEqual(transport.calls("presence", "set_idle").map(\.args), [["acc": .string(Self.waker), "since": .number(Double(IdleReport.microseconds(Self.left)))]])
        XCTAssertEqual(transport.calls("conn", "set_active").map(\.args), [["active": .number(0)]])
        XCTAssertEqual(IdleReport.shared.stamps, [Self.waker: IdleReport.microseconds(Self.left)], "cleared when the person is back")
        XCTAssertEqual(app.store.status, "locked")
    }

    func testASceneBuiltInTheBackgroundDoesNotLockTheStoreUnderAWake() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let wake = Task { await env.handleSenderlessPush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        await env.handleScenePhase(.background)
        XCTAssertEqual(app.store.status, "call")

        connect(transport)
        let settled = await wake.value
        XCTAssertTrue(settled)
        XCTAssertEqual(app.store.status, "locked", "the wake locks what it opened")
    }

    func testTheLastOfTwoWakesLocksTheStore() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let first = Task { await env.handleSenderlessPush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        connect(transport)
        try await Task.sleep(for: .seconds(1))
        let second = Task { await env.handleSenderlessPush(account: Self.waker) }
        _ = await first.value
        XCTAssertEqual(app.store.status, "call", "the second still needs it")
        _ = await second.value
        XCTAssertEqual(app.store.status, "locked")
    }

    func testComingToTheFrontLocksTheStoreUnderAWake() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let wake = Task { await env.handleSenderlessPush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        await env.handleScenePhase(.active)
        XCTAssertEqual(app.store.status, "locked")
        let settled = await wake.value
        XCTAssertFalse(settled)
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertEqual(app.store.status, "locked")
    }

    func testAStoreAWakeOpensAfterTheReturnIsLockedAsTheWakeEnds() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let answer = transport.onSend
        let held = HeldFrame()
        transport.onSend = { frame in
            if frame.module == "storage", frame.method == "unlock" { held.frame = frame } else { answer?(frame) }
        }
        let wake = Task { await env.handleSenderlessPush(account: Self.waker) }
        await waitUntil { held.frame != nil }
        await env.handleScenePhase(.active)
        if let frame = held.frame { answer?(frame) }
        _ = await wake.value
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
        XCTAssertEqual(app.store.status, "locked")
    }

    // a wake-up over the public path: on a stock server all a call or a room's message says, and what every receipt says

    func testAWakeUpForAReceiptConnectsTellsNothingAndLocksWhatItOpened() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let center = CountingCenter()
        env.localNotices.center = center
        let wake = Task { await env.handleWakePush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        XCTAssertEqual(transport.last("conn", "resume")?.args, ["acc": .string(Self.waker)], "the account the tag names, no other")
        XCTAssertEqual(app.store.status, "call", "the messages stay closed")

        connect(transport)
        let came = await wake.value
        XCTAssertFalse(came, "nothing came")
        XCTAssertEqual(center.posted, 0, "and nothing is shown for it")
        XCTAssertEqual(app.store.status, "locked")
        XCTAssertFalse(env.pinGatePassed)
    }

    func testAWakeUpThatBringsAMessageTellsOfItByTheUsualRules() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let center = CountingCenter()
        env.localNotices.center = center
        env.localNotices.mutes = { AppMuteMirror() }
        env.localNotices.burst = .zero
        let wake = Task { await env.handleWakePush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        connect(transport)
        transport.emit("notify", "Sealed", [
            "acc": .string(Self.waker), "chat": "ann@example.org", "kind": "chat", "encrypted": false, "silent": false, "timestamp": 2
        ])
        let came = await wake.value
        XCTAssertTrue(came)
        XCTAssertEqual(center.posted, 1)
        XCTAssertEqual(app.store.status, "locked")
    }

    func testACallThatIsOnWhenAWakeEndsKeepsItsSessionAndTheStore() async throws {
        let app = try await wokenApp()
        let (env, transport) = (app.env, app.transport)
        let calls = try XCTUnwrap(env.calls)
        let wake = Task { await env.handleWakePush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count == 1 }
        calls.beginGroupCall()
        connect(transport)
        let came = await wake.value
        XCTAssertTrue(came)
        XCTAssertEqual(app.store.status, "call", "the call goes on")
        XCTAssertEqual(transport.calls("conn", "suspend").count, 0)
        XCTAssertEqual(transport.calls("storage", "lock").count, 0)

        calls.endGroupCall()
        // a call's end says so twice at once, for the ring and for the call: the store is locked once, where the
        // second `storage lock` of two was refused by a store the first had locked
        let ring = Task { @MainActor in await calls.onCallOver?() }
        let call = Task { @MainActor in await calls.onCallOver?() }
        await ring.value
        await call.value
        XCTAssertEqual(app.store.status, "locked", "its end locks the store")
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
    }

    /// iOS froze the app before the close after the way out had its answers: the next wake closes the messages
    func testAWakeClosesTheMessagesAStalledCloseLeftOpen() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        let answer = transport.onSend
        let accounts: @Sendable (FakeTransport.SentFrame) -> Void = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "account list": transport.answer(token, [.string(Self.waker)])
            case "account get": transport.answer(token, ["jid": .string(Self.waker), "enabled": true])
            default: answer?(frame)
            }
        }
        transport.onSend = accounts
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.handleScenePhase(.active)
        env.awayCloseWait = .milliseconds(60)
        await env.handleScenePhase(.background)
        // a backend at work on what came: it says nothing of the store while the close asks
        transport.onSend = { frame in
            if frame.module == "storage", frame.method == "status" { return }
            accounts(frame)
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.status, "unlocked", "frozen with the messages open")
        XCTAssertEqual(transport.calls("storage", "close_main").count, 0)

        transport.onSend = accounts
        let wake = Task { await env.handleWakePush(account: Self.waker) }
        await waitUntil { transport.calls("conn", "resume").count >= 1 }
        connect(transport)
        _ = await wake.value
        XCTAssertEqual(transport.calls("storage", "close_main").count, 1)
        XCTAssertEqual(store.status, "call", "the messages are closed, the calls stay")
        XCTAssertTrue(env.pinGatePassed, "and the return opens them with no prompt")
    }

    /// the store as a wake for a call leaves it, the lock screen over it
    func testAStartOverWithTheCallTierAloneOpenWithdrawsThePushTargets() async throws {
        let defaults = UserDefaults.standard
        let before = defaults.string(forKey: "push.declaredToken.regular")
        defaults.set("aa11", forKey: "push.declaredToken.regular")
        defer { defaults.set(before, forKey: "push.declaredToken.regular") }
        let app = try await wokenApp()
        let opened = await app.env.unlockToAnswer()
        XCTAssertTrue(opened)
        XCTAssertEqual(app.store.status, "call")
        _ = await app.env.resetStore()
        let order = app.transport.sentMethods
        XCTAssertEqual(app.transport.last("push", "remove_target")?.args["acc"], .string(Self.waker))
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "push remove_target")), try XCTUnwrap(order.firstIndex(of: "storage destroy")))
    }

    func testAWakeUpInFrontOpensNothing() async throws {
        let app = try await wokenApp()
        await app.env.handleScenePhase(.active)
        app.transport.clear()
        let came = await app.env.handleWakePush(account: Self.waker)
        XCTAssertFalse(came)
        XCTAssertEqual(app.transport.calls("storage", "unlock").count, 0)
        XCTAssertEqual(app.transport.calls("conn", "resume").count, 0)
        XCTAssertEqual(app.store.status, "locked")
    }
}

/// counts what is posted and shows none of it
@MainActor
private final class CountingCenter: LocalNoticeCenter {
    var posted = 0

    func post(_: LocalNotice) async {
        posted += 1
    }

    func delivered() async -> [AppNoticeFold.Delivered] {
        []
    }

    func remove(_: [String]) {}
}

/// the secret chats, whose keys go with the open messages
extension TieredPinGateTests {
    /// libtacky drops a secret chat's keys with the account's client and tells nobody: the other side would write on
    /// into nothing
    func testASecretChatIsEndedBeforeTheMessagesCloseOrTheStoreLocks() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        let me = try BareJID("me@example.org")
        let chat = "ann@example.org/phone"
        let key = SecretChat.key(me.rawValue, chat)
        env.heldLiveSecrets = { [(me, chat)] }
        transport.clear()

        await env.closeMainWhileAway()
        var order = transport.sentMethods
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "otr end")), try XCTUnwrap(order.firstIndex(of: "storage close_main")))
        XCTAssertEqual(transport.last("otr", "end")?.args, ["acc": .string(me.rawValue), "jid": .string(chat)])
        XCTAssertTrue(env.secretsLeft.contains(key))

        // the next going away finds none live and still says this one was left; started again, it no longer does
        env.heldLiveSecrets = { [] }
        await env.endSecretChats()
        XCTAssertTrue(env.secretsLeft.contains(key))
        await env.reopenAfterAway()
        transport.emit("chatlist", "Item", ["acc": .string(me.rawValue), "item": ["jid": .string(chat), "kind": "secret", "otr_state": "encrypted"]])
        await waitUntil { await MainActor.run { !env.secretsLeft.contains(key) } }

        env.heldLiveSecrets = { [(me, chat)] }
        transport.clear()
        await env.lock()
        order = transport.sentMethods
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "otr end")), try XCTUnwrap(order.firstIndex(of: "storage lock")))
        XCTAssertTrue(env.secretsLeft.contains(key))
    }

    func testARowFromBeforeTheEndDoesNotUndoThatWeLeft() async throws {
        let store = TieredStore(status: "locked", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        let me = try BareJID("me@example.org")
        let chat = "ann@example.org/phone"
        let key = SecretChat.key(me.rawValue, chat)
        env.heldLiveSecrets = { [(me, chat)] }
        let answer = transport.onSend
        let held = HeldFrame()
        transport.onSend = { frame in
            if frame.module == "otr", frame.method == "end" { held.frame = frame } else { answer?(frame) }
        }
        let ending = Task { await env.endSecretChats() }
        await waitUntil { held.frame != nil }
        transport.emit("chatlist", "Item", ["acc": .string(me.rawValue), "item": ["jid": .string(chat), "kind": "secret", "otr_state": "encrypted"]])
        await waitUntil { await MainActor.run { !env.secretsLeft.contains(key) } }
        answer?(try XCTUnwrap(held.frame))
        await ending.value
        XCTAssertTrue(env.secretsLeft.contains(key))
    }
}

private final class HeldFrame: @unchecked Sendable {
    private let lock = NSLock()
    private var held: FakeTransport.SentFrame?

    var frame: FakeTransport.SentFrame? {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}
