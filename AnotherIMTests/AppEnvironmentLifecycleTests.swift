import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The backend as the environment's own paths see it: `storage status` and
/// `storage info` as the test sets them, the requests that move the store
/// moving it the way storage.tcl does, any method refusable in the
/// backend's words, and the accounts listed with their enabled flag.
final class EnvironmentStore: @unchecked Sendable {
    private struct Refusal: Error {
        let message: String
    }

    private let lock = NSLock()
    private var state: String
    private var lockInfo: [String: JSONValue]
    private var refusals: [String: String] = [:]
    private var listed: [String: Bool] = [:]
    private var unlockMoves = true

    init(status: String, info: [String: JSONValue] = ["slots": ["device"]]) {
        state = status
        lockInfo = info
    }

    var status: String {
        get { lock.withLock { state } }
        set { lock.withLock { state = newValue } }
    }

    var info: [String: JSONValue] {
        get { lock.withLock { lockInfo } }
        set { lock.withLock { lockInfo = newValue } }
    }

    /// `storage unlock` succeeds and the status stays where it was.
    var unlockLeavesStatus: Bool {
        get { lock.withLock { !unlockMoves } }
        set { lock.withLock { unlockMoves = !newValue } }
    }

    func refuse(_ method: String, _ message: String = "refused") {
        lock.withLock { refusals[method] = message }
    }

    func allow(_ method: String) {
        _ = lock.withLock { refusals.removeValue(forKey: method) }
    }

    /// The accounts `account list` names, and whether `account get` says each is enabled.
    func list(_ accounts: [String: Bool]) {
        lock.withLock { listed = accounts }
    }

    /// Answer every request `transport` sends.
    func serve(_ transport: FakeTransport) {
        transport.onSend = { [weak transport, self] frame in
            guard let transport, let token = frame.token else { return }
            switch reply(frame) {
            case .success(let data): transport.answer(token, data)
            case .failure(let refusal): transport.fail(token, refusal.message)
            }
        }
    }

    private func reply(_ frame: FakeTransport.SentFrame) -> Result<JSONValue, Refusal> {
        let method = "\(frame.module) \(frame.method)"
        return lock.withLock {
            if let message = refusals[method] { return .failure(Refusal(message: message)) }
            switch method {
            case "storage status":
                return .success(.string(state))

            case "storage info":
                return .success(.object(lockInfo))

            case "storage unlock":
                if unlockMoves { state = "unlocked" }
                return .success("")

            case "storage lock", "storage cancel_pending":
                state = "locked"
                return .success("")

            case "storage encrypt":
                state = "unlocked"
                return .success("")

            case "storage destroy":
                state = "plaintext"
                return .success("")

            case "account list":
                return .success(.array(listed.keys.sorted().map(JSONValue.string)))

            case "account get":
                return .success(["jid": frame.args["acc"], "enabled": .bool(listed[frame.args["acc"].stringValue] ?? false)])

            default:
                return .success(.null)
            }
        }
    }
}

/// A transport that can refuse to start, the way `tacky_create` can fail,
/// and otherwise is the fake it wraps.
final class StartGate: TackyTransport, @unchecked Sendable {
    let inner = FakeTransport()
    private let lock = NSLock()
    private var refusing = false
    private var attempts = 0

    var refusesStart: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }

    var startAttempts: Int { lock.withLock { attempts } }

    func start(sink: @escaping @Sendable (String) -> Void) throws {
        let refuse = lock.withLock {
            attempts += 1
            return refusing
        }
        if refuse { throw TackyTransportError.createFailed }
        try inner.start(sink: sink)
    }

    func send(_ frame: String) { inner.send(frame) }
    func stop() { inner.stop() }
}

/// What the tests change outside the environment, put back afterwards: the
/// device key, the PIN-chosen flag, the push tokens declared, the mute mirror.
@MainActor
final class EnvironmentSnapshot {
    private static let defaultsKeys = [AppEnvironment.pinChosenKey, "push.declaredToken.regular", "push.declaredToken.voIP"]
    private let defaults: [String: Any]
    private let mirror: Data?

    init() throws {
        defaults = Self.defaultsKeys.reduce(into: [:]) { saved, key in
            saved[key] = UserDefaults.standard.object(forKey: key)
        }
        mirror = try? Data(contentsOf: AppSharedPaths.muteMirrorURL())
        for key in Self.defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        AppDeviceKey.reset()
        _ = try AppDeviceKey.loadOrCreate()
    }

    func restore() throws {
        for key in Self.defaultsKeys {
            UserDefaults.standard.set(defaults[key], forKey: key)
        }
        let url = try AppSharedPaths.muteMirrorURL()
        if let mirror {
            try mirror.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        AppDeviceKey.reset()
    }
}

/// An environment over `store`, with nobody at the device to ask (no
/// passcode): no sheet ever appears.
@MainActor
func gatedEnvironment(_ store: EnvironmentStore, presence: PresenceKeys? = nil) -> (AppEnvironment, FakeTransport) {
    let transport = FakeTransport()
    store.serve(transport)
    let nobody = StandInPerson()
    nobody.available = false
    return (AppEnvironment.makeForTesting(transport: transport, presence: presence ?? nobody.keys), transport)
}

/// `AppEnvironment` around the gate: a backend that will not start and the
/// Retry after it, one that died, a leftover migration; the store's events
/// moving the root; the mute mirror the extension reads; the push targets
/// declared and withdrawn; the scene phase suspending the sessions and the
/// app's own auto-lock; a live call ended for the account going away.
@MainActor
final class AppEnvironmentLifecycleTests: XCTestCase {
    private let me = "me@example.org"
    private var snapshot: EnvironmentSnapshot?

    override func setUp() async throws {
        try await super.setUp()
        snapshot = try EnvironmentSnapshot()
    }

    override func tearDown() async throws {
        try snapshot?.restore()
        try await super.tearDown()
    }

    /// The person past the lock screen: an open store, its accounts disabled
    /// (so the root is the welcome, never the chats and their notification question).
    private func openApp(_ store: EnvironmentStore) async throws -> (AppEnvironment, FakeTransport) {
        let (env, transport) = gatedEnvironment(store)
        await env.bootstrap()
        let error = await env.unlockWithSystem()
        XCTAssertNil(error)
        XCTAssertTrue(env.pinGatePassed)
        return (env, transport)
    }

    // MARK: - Starting

    func testABackendThatCannotStartIsAFailureAndRetryTriesAgain() async throws {
        let gate = StartGate()
        gate.refusesStart = true
        let store = EnvironmentStore(status: "plaintext")
        store.serve(gate.inner)
        let env = AppEnvironment.makeForTesting(transport: gate)

        await env.bootstrap()
        XCTAssertEqual(env.rootState, .failed(TackyTransportError.createFailed.localizedDescription))
        await env.retryBootstrap()
        XCTAssertEqual(gate.startAttempts, 2)
        XCTAssertEqual(env.rootState, .failed(TackyTransportError.createFailed.localizedDescription))

        gate.refusesStart = false
        await env.retryBootstrap()
        XCTAssertEqual(env.rootState, .setUp)
    }

    func testRetryAfterTheBackendDiedStartsAFreshOne() async throws {
        let gate = StartGate()
        let store = EnvironmentStore(status: "plaintext")
        store.serve(gate.inner)
        let env = AppEnvironment.makeForTesting(transport: gate)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .setUp)

        gate.inner.emit("backend", "Dead", ["error": ""])
        await waitUntil { @MainActor in env.rootState != .setUp }
        XCTAssertEqual(env.rootState, .failed("The backend stopped."))

        gate.refusesStart = true
        await env.retryBootstrap()
        XCTAssertEqual(env.rootState, .failed(TackyTransportError.createFailed.localizedDescription), "the new one did not start either")

        gate.refusesStart = false
        await env.retryBootstrap()
        XCTAssertEqual(env.rootState, .setUp)
        XCTAssertEqual(gate.startAttempts, 3)

        gate.inner.emit("backend", "Dead", ["error": "tcl panic"])
        await waitUntil { @MainActor in env.rootState == .failed("tcl panic") }
    }

    func testALeftoverMigrationIsDroppedAndAStateNotKnownIsAFailure() async throws {
        let (env, transport) = gatedEnvironment(EnvironmentStore(status: "pending-encrypt"))
        await env.bootstrap()
        XCTAssertEqual(transport.calls("storage", "cancel_pending").count, 1)
        XCTAssertEqual(env.rootState, .locked)

        let (odd, _) = gatedEnvironment(EnvironmentStore(status: "melting"))
        await odd.bootstrap()
        guard case .failed = odd.rootState else { return XCTFail("\(odd.rootState)") }
    }

    // MARK: - The store's events

    func testTheStoresEventsMoveTheRoot() async throws {
        let store = EnvironmentStore(status: "locked")
        store.list([me: false])
        let (env, transport) = try await openApp(store)
        XCTAssertEqual(env.rootState, .welcome(.allDisabled))

        let scope = env.clientScopeRevision
        store.status = "locked"
        transport.emit("storage", "Locked", ["reason": "manual"])
        await waitUntil { @MainActor in env.rootState == .locked }
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertGreaterThan(env.clientScopeRevision, scope)

        // The person's unlock passed while the store still says locked.
        store.unlockLeavesStatus = true
        _ = await env.unlockWithSystem()
        XCTAssertTrue(env.pinGatePassed)
        XCTAssertEqual(env.rootState, .locked)
        store.status = "unlocked"
        transport.emit("storage", "Unlocked", ["tier": "call"])
        await settle()
        XCTAssertEqual(env.rootState, .locked, "the call tier is not the app's")
        transport.emit("storage", "Unlocked", ["tier": "main"])
        await waitUntil { @MainActor in env.rootState == .welcome(.allDisabled) }

        let accounts = env.accountsRevision
        store.list([me: false, "work@example.com": false])
        transport.emit("account", "Added", ["acc": "work@example.com"])
        await waitUntil { @MainActor in env.accountsRevision > accounts }
        XCTAssertEqual(env.accounts.map(\.bareJID.rawValue), [me, "work@example.com"])

        store.status = "plaintext"
        transport.emit("storage", "Destroyed")
        await waitUntil { @MainActor in env.rootState == .setUp }
        XCTAssertFalse(env.pinGatePassed)
    }

    func testTheMuteMirrorFollowsTheChatListAndTheNotifySettings() async throws {
        let (env, transport) = gatedEnvironment(EnvironmentStore(status: "locked"))
        await env.bootstrap()
        let bob = "bob@example.org"
        let room = "club@conference.example.org"

        transport.emit("chatlist", "Item", acc: me, ["item": ["jid": .string(bob), "name": "Bob", "muted": true, "muted_until": "never"]])
        await waitUntil { AppMuteMirror.load().isMuted(account: "me@example.org", jid: bob) }
        transport.emit("notify", "Settings", acc: me, ["jid": .string(bob), "muted": false])
        await waitUntil { !AppMuteMirror.load().isMuted(account: "me@example.org", jid: bob) }
        transport.emit("notify", "Settings", acc: me, ["jid": .string(room + "?join"), "muted": true, "until": "2999-01-01T00:00:00Z"])
        await waitUntil { AppMuteMirror.load().isMuted(account: "me@example.org", jid: room) }
        XCTAssertNotNil(env.calls)
    }

    func testAReadPointMovedElsewhereWithdrawsThatChatsNoticesOnly() async throws {
        let (env, transport) = gatedEnvironment(EnvironmentStore(status: "locked"))
        await env.bootstrap()
        let account = try BareJID(me)
        let thread = ChatNotificationWithdrawal.thread(account: account, chat: "bob@example.org")
        let delivered = [(identifier: "n1", thread: thread), (identifier: "n2", thread: "other"), (identifier: "n3", thread: thread)]
        XCTAssertEqual(ChatNotificationWithdrawal.identifiers(in: thread, of: delivered), ["n1", "n3"])

        transport.emit("message", "OwnRead", acc: me, ["jid": "bob@example.org", "timestamp": 5])
        await ChatNotificationWithdrawal.withdraw(account: account, chat: "bob@example.org")
        await settle()
        XCTAssertNotEqual(env.rootState, .loading)
    }

    func testARefusedCertificateIsAskedAboutAtTheRoot() async throws {
        let (env, transport) = gatedEnvironment(EnvironmentStore(status: "locked"))
        await env.bootstrap()
        transport.emit("account", "CertificateUntrusted", acc: me, [
            "source": "xmpp", "host": "example.org", "reason": "self_signed", "sha256": "AB:AB", "changed": false
        ])
        await waitUntil { @MainActor in env.pendingCertificate != nil }
        XCTAssertEqual(env.pendingCertificate?.host, "example.org")
    }

    // MARK: - Push

    func testPushTargetsAreDeclaredPerAccountAndAReplacedTokensIsRemoved() async throws {
        // A store a wake opened: open for push, the root behind the lock screen.
        let store = EnvironmentStore(status: "unlocked")
        store.list([me: true])
        let (env, transport) = gatedEnvironment(store)
        await env.bootstrap()
        XCTAssertEqual(env.rootState, .locked)
        _ = try await env.reloadAccounts()
        UserDefaults.standard.set("dead", forKey: "push.declaredToken.regular")

        await env.registerPushToken(Data([0x01, 0x02]))
        XCTAssertEqual(transport.args("push", "remove_target")["node"], "dead", "the token of before")
        let declared = try XCTUnwrap(transport.last("push", "set_target"))
        XCTAssertEqual(declared.args["acc"].stringValue, me)
        XCTAssertEqual(declared.args["node"], "0102")
        XCTAssertFalse(declared.args["options"].isNull)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "push.declaredToken.regular"), "0102")

        transport.clear()
        await env.registerPushToken(Data([0x01, 0x02]))
        XCTAssertTrue(transport.calls("push", "set_target").isEmpty, "the same token: nothing to say")

        await env.registerVoIPPushToken(Data([0xAB]))
        XCTAssertEqual(Set(transport.calls("push", "set_target").map { $0.args["node"].stringValue }), ["0102", "ab"], "both, together")
        await env.registerVoIPPushToken(Data([0xAB]))

        transport.clear()
        await env.invalidateVoIPPushToken()
        XCTAssertEqual(transport.calls("push", "remove_target").map { $0.args["node"].stringValue }, ["ab"])
        await env.invalidateVoIPPushToken()
        XCTAssertEqual(transport.calls("push", "remove_target").count, 1, "no token, nothing to withdraw")

        transport.clear()
        await env.accountSignedIn(try BareJID("work@example.com"))
        XCTAssertEqual(transport.args("push", "set_target")["acc"], "work@example.com")
        try await env.setAccountEnabled(false, for: try BareJID(me))
        XCTAssertEqual(transport.args("push", "remove_target")["acc"].stringValue, me, "a disabled account's target goes")
    }

    // MARK: - Accounts

    func testTheAccountsAreReadOnceWhenNoneAreKnown() async throws {
        let store = EnvironmentStore(status: "locked")
        store.list([me: true])
        let (env, transport) = gatedEnvironment(store)
        await env.bootstrap()
        let first = try await env.accounts()
        XCTAssertEqual(first.map(\.bareJID.rawValue), [me])
        _ = try await env.accounts()
        XCTAssertEqual(transport.calls("account", "list").count, 1)
    }

    func testDisablingOrRemovingTheAccountOfALiveCallEndsTheCall() async throws {
        let store = EnvironmentStore(status: "locked")
        store.list([me: false])
        let (env, transport) = try await openApp(store)
        let calls = try XCTUnwrap(env.calls)

        transport.emit("calls", "Outgoing", acc: me, ["sid": "s1", "to": "alice@example.org"])
        await waitUntil { @MainActor in calls.activeAccount != nil }
        try await env.setAccountEnabled(false, for: try BareJID(me))
        XCTAssertEqual(transport.args("calls", "hangup")["sid"], "s1")
        XCTAssertNil(calls.activeCall)

        transport.emit("calls", "Outgoing", acc: me, ["sid": "s2", "to": "alice@example.org"])
        await waitUntil { @MainActor in calls.activeAccount != nil }
        try await env.removeAccountLocally(AccountRecord(bareJID: try BareJID(me), enabled: false))
        XCTAssertEqual(transport.args("calls", "hangup")["sid"], "s2")
        XCTAssertNil(calls.activeCall)
    }

    // MARK: - The scene phase

    func testInTheBackgroundTheSessionsAreSuspendedSaveALiveCallsAccount() async throws {
        let store = EnvironmentStore(status: "locked")
        store.list([me: false])
        let (env, transport) = try await openApp(store)
        let calls = try XCTUnwrap(env.calls)
        transport.emit("conn", "State", acc: me, ["state": "connected"])
        transport.emit("conn", "State", acc: "work@example.com", ["state": "connected"])
        transport.emit("calls", "Outgoing", acc: me, ["sid": "s1", "to": "alice@example.org"])
        await waitUntil { @MainActor in calls.activeAccount != nil }
        transport.clear()

        await env.handleScenePhase(.background)
        XCTAssertEqual(transport.args("conn", "set_active")["active"], .number(0))
        XCTAssertEqual(transport.calls("conn", "suspend").map { $0.args["acc"].stringValue }, ["work@example.com"])

        await calls.terminateActiveCall()
        transport.clear()
        await env.handleScenePhase(.inactive)
        await env.handleScenePhase(.background)
        XCTAssertEqual(transport.calls("conn", "suspend").count, 1)
        XCTAssertTrue(transport.args("conn", "suspend")["acc"].isNull, "every account")
    }

    func testBackFromTheBackgroundAfterTheDelayTheAppLocks() async throws {
        let store = EnvironmentStore(status: "locked", info: ["slots": ["device"], "autolock": 3600])
        let (env, transport) = try await openApp(store)

        await env.handleScenePhase(.background)
        await env.handleScenePhase(.active)
        XCTAssertTrue(transport.calls("storage", "lock").isEmpty, "an hour has not passed")
        XCTAssertTrue(env.pinGatePassed)

        store.info = ["slots": ["device"], "autolock": 1]
        await env.handleScenePhase(.background)
        try await Task.sleep(for: .milliseconds(1100))
        await env.handleScenePhase(.active)
        XCTAssertEqual(transport.calls("storage", "lock").count, 1)
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertEqual(env.rootState, .locked)
    }

    func testALockOrARelockTheBackendRefusesStillClosesTheApp() async throws {
        let store = EnvironmentStore(status: "locked")
        let (env, _) = try await openApp(store)
        store.refuse("storage lock")
        await env.lock()
        XCTAssertFalse(env.pinGatePassed)
        XCTAssertEqual(env.rootState, .locked, "the store says unlocked; the person has to pass again")

        // A wake's store, which coming to the front would lock again.
        await env.handleScenePhase(.active)
        XCTAssertEqual(env.rootState, .locked)
    }

    func testAnAnswerFromTheLockScreenWithoutTheDeviceKeyCannotOpenTheStore() async throws {
        let (env, transport) = gatedEnvironment(EnvironmentStore(status: "locked"))
        await env.bootstrap()
        AppDeviceKey.reset()
        let opened = await env.unlockToAnswer()
        XCTAssertFalse(opened)
        XCTAssertTrue(transport.calls("storage", "unlock").isEmpty)
    }
}
