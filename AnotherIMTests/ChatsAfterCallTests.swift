@testable import AnotherIM
import XCTest

/// a count shared with the transport's thread
private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int

    init(_ value: Int) { left = value }

    var value: Int {
        get { lock.withLock { left } }
        set { lock.withLock { left = newValue } }
    }

    /// one fewer, if any is left
    func take() -> Bool {
        lock.withLock {
            guard left > 0 else { return false }
            left -= 1
            return true
        }
    }
}

extension TieredPinGateTests {
    // the person unlocked beside a call answered on the lock screen: libtacky keeps the call's account in the call tier
    // till the call is over and tells nobody when its chats are there
    func testTheChatsAreReadAgainOnceTheCallTheyWereOpenedUnderIsOver() async throws {
        let store = TieredStore(status: "call", split: true)
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(store, presence)
        let me: JSONValue = "me@example.org"
        let refusals = Tally(.max)
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "account list": transport.answer(token, [me])

            case "account get": transport.answer(token, ["jid": me, "enabled": true])

            case "bookmarks default_nick" where refusals.take():
                transport.fail(token, Self.mainTierClosed)

            case "bookmarks default_nick": transport.answer(token, "")

            default: answer?(frame)
            }
        }
        await env.bootstrap()
        let calls = try XCTUnwrap(env.calls)
        calls.beginGroupCall()
        let error = await env.unlockWithDevice()
        XCTAssertNil(error)
        XCTAssertEqual(store.status, "unlocked", "the messages open beside the call")
        transport.emit("conn", "State", ["acc": me, "state": "connected"])
        await settle()
        let screens = env.clientScopeRevision
        let reopened = Tally(0)
        let heard = NotificationCenter.default.addObserver(forName: .appMessagesReopened, object: env, queue: nil) { _ in reopened.value += 1 }
        defer { NotificationCenter.default.removeObserver(heard) }
        transport.clear()

        await calls.onCallOver?()
        await settle()
        XCTAssertEqual(transport.calls("bookmarks", "default_nick").count, 0, "the call is still on")

        refusals.value = 1
        calls.endGroupCall()
        await calls.onCallOver?()
        await calls.onCallOver?()
        await waitUntil { reopened.value > 0 }
        await settle()
        XCTAssertEqual(reopened.value, 1)
        XCTAssertEqual(transport.calls("bookmarks", "default_nick").count, 2, "asked until the account is built again")
        XCTAssertEqual(transport.calls("conn", "pull").count, 1, "the open chat retries what failed")
        XCTAssertEqual(env.clientScopeRevision, screens, "the screens stay")
    }

    func testACallWithTheChatsOpenBeforeItReadsNothingAgain() async throws {
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(TieredStore(status: "locked", split: true), presence)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        let calls = try XCTUnwrap(env.calls)
        calls.beginGroupCall()
        calls.endGroupCall()
        await calls.onCallOver?()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.calls("bookmarks", "default_nick").count, 0)
    }

    private nonisolated static let mainTierClosed =
        "bookmarks default_nick: the main tier is closed (storage `call`): this account's client has no bookmarks module until it opens"

    func testARefusalForWantOfTheChatsIsSaidInOurWords() {
        let refused = TackyError.backend(Self.mainTierClosed)
        XCTAssertTrue(refused.isMainTierClosed)
        XCTAssertEqual(refused.localizedDescription, "Not available until the call ends")
        XCTAssertEqual(XMPPError.from(refused).message, "Not available until the call ends")
        XCTAssertEqual(XMPPError.from(TackyError.backend("incorrect pin")).message, "incorrect pin")
    }
}
