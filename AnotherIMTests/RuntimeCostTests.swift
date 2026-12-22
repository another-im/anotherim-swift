import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// What opening a chat, a room and the contacts asks of the backend, and that an answer which never comes holds
/// nothing else.
@MainActor
final class RuntimeCostTests: XCTestCase {
    private let me = "me@example.org"
    private let room = "team@conference.example.org"
    private lazy var owner = try! BareJID(me) // swiftlint:disable:this force_try

    private func environment(
        store: FakeSyncStore = FakeSyncStore(), _ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?
    ) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests(store: store) { frame in
            if frame.module == "account", frame.method == "list" { return ["me@example.org"] }
            if frame.module == "account", frame.method == "get" { return ["jid": "me@example.org", "enabled": true] }
            return reply(frame)
        }
        return (env, transport)
    }

    // MARK: - Opening a chat

    /// the first page is drawn with nothing else answered
    func testTheFirstPageWaitsForNoOtherRead() async throws {
        let (env, transport) = try await environment { frame in
            guard frame.module == "message", frame.method == "history" else { return nil }
            return [[
                "timestamp": 1_780_000_000_000_000, "id": "r1", "jid": "ann@example.org", "from_jid": "ann@example.org",
                "content": ["type": "text", "body": "hi"]
            ]]
        }
        transport.clear()
        let model = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID("ann@example.org"))
        let start = Task { await model.start() }
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        XCTAssertTrue(transport.calls("conn", "pull").isEmpty, "the state is read, not said to everyone again")
        model.stop()
        start.cancel()
    }

    /// a hidden person's rows are never drawn unfolded first, by nick or by the real JID their room shows
    func testAHiddenPersonsMessagesAreFoldedFromTheFirstFrame() async throws {
        for key in ["nick:ann", "jid:ann@example.org"] {
            let store = FakeSyncStore(["hide/\(room)/\(key)": "{\"nick\":\"ann\",\"at\":1}"])
            let room = room
            let (env, _) = try await environment(store: store) { frame in
                switch (frame.module, frame.method) {
                case ("message", "history"):
                    return [[
                        "timestamp": 1_780_000_000_000_000, "id": "r1", "jid": .string(room), "from_jid": .string("\(room)/ann"),
                        "nick": "ann", "content": ["type": "text", "body": "hi"]
                    ]]

                case ("muc", "occupants"):
                    Thread.sleep(forTimeInterval: 0.05)
                    return [[
                        "nick": "ann", "jid": "ann@example.org/phone", "role": "participant", "affiliation": "member",
                        "caps": [
                            "ban": false, "grant_membership": false, "grant_voice": false, "kick": false, "make_moderator": false,
                            "revoke_membership": false, "revoke_voice": false
                        ]
                    ]]

                default:
                    return .null
                }
            }
            let entry = ChatEntry(["jid": .string("\(room)?join"), "kind": "muc", "source": "bookmark"])
            let model = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(room), entry: entry)
            var first: ChatHideMenu?
            let watch = model.$items.sink { items in
                guard first == nil, let row = items.lazy.compactMap({ item -> TackyMessage? in
                    if case .message(let container) = item { container.message } else { nil }
                }).first else { return }
                first = model.hideMenu(row)
            }
            await model.start()
            await waitUntil { await MainActor.run { !model.messages.isEmpty } }
            XCTAssertEqual(first, .folded, key)
            watch.cancel()
            model.stop()
        }
    }

    /// two who need the store at once share one read, and neither goes on before it lands
    func testTheStoreIsReadOnceForAllWhoWaitForIt() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let me = me
        let waiting = (0 ..< 3).map { _ in
            Task {
                await api.syncEnsureLoaded(me)
                return api.sync.entries(me, prefix: "hide/").count
            }
        }
        await waitUntil { !transport.calls("sync", "list").isEmpty }
        await settle()
        XCTAssertEqual(transport.calls("sync", "list").count, 1)
        transport.answer(try XCTUnwrap(transport.last("sync", "list")?.token), [
            "entries": [["ns": "shared", "key": "hide/r/nick:ann", "exists": true, "ts": 1, "value": "{}"]], "more": false, "last": ""
        ])
        for task in waiting {
            let seen = await task.value
            XCTAssertEqual(seen, 1)
        }
    }

    // MARK: - Contacts

    private func contacts(_ rows: JSONValue, card: JSONValue? = nil) async throws -> (ContactsListViewModel, FakeTransport) {
        let (env, transport) = try await environment { frame in
            switch "\(frame.module) \(frame.method)" {
            case "roster get": return rows
            case "blocking list": return []
            case "nick get": return ""
            case "vcard fetch": return card
            default: return .null
            }
        }
        return (ContactsListViewModel(appEnv: env), transport)
    }

    /// the engine tells apart addresses that are one to us: the first stays, the page does not crash
    func testARosterNamingOnePersonTwiceIsOneRow() async throws {
        let (model, _) = try await contacts([["jid": "a@x", "name": "Ann", "subscription": "both"], ["jid": "A@x", "name": "Other", "subscription": "both"]])
        await model.activate()
        XCTAssertEqual(model.displayName(for: try BareJID("a@x"), owner: owner), "Ann")
    }

    func testASilentServersCardHoldsNeitherThePageNorTheNextEntry() async throws {
        let (model, transport) = try await contacts([["jid": "a@x", "subscription": "both"], ["jid": "b@x", "subscription": "both"]])
        await model.activate()
        XCTAssertTrue(model.hasLoaded)
        await waitUntil { transport.calls("vcard", "fetch").count == 2 }
        model.deactivate()
        transport.clear()
        await model.activate()
        XCTAssertEqual(transport.sentMethods, [], "nothing changed, nothing is asked")
    }

    func testOnlyWhatChangedWhileAwayIsAskedOnComingBack() async throws {
        let (model, transport) = try await contacts([["jid": "a@x", "name": "Ann", "subscription": "both"], ["jid": "b@x", "name": "Bob", "subscription": "both"]])
        await model.activate()
        XCTAssertEqual(transport.calls("presence", "get").count, 2)
        model.deactivate()
        transport.clear()
        for _ in 0 ..< 5 { transport.emit("presence", "Changed", ["acc": .string(me), "jid": "b@x/phone"]) }
        await settle()
        XCTAssertEqual(transport.sentMethods, [], "not shown: noted alone")
        await model.activate()
        XCTAssertEqual(transport.calls("presence", "get").map { $0.args["jid"].stringValue }, ["b@x"])
        XCTAssertTrue(transport.calls("roster", "get").isEmpty)
    }

    // MARK: - The events

    /// a trust list that is never answered holds the question about the device, not what is told next
    func testAnUnansweredReadHoldsNoLaterEvent() async throws {
        let (env, transport) = try await environment { _ in nil }
        let opening = Task { await env.bootstrap() }
        defer { opening.cancel() }
        await waitUntil { !transport.calls("storage", "status").isEmpty }
        await settle()
        transport.emit("omemo", "NewDevice", ["acc": .string(me), "jid": "ann@example.org", "device": 1, "fingerprint": "aa", "own": false, "profiles": ["v2"]])
        await waitUntil { !transport.calls("omemo", "trust_list").isEmpty }
        transport.emit("blocking", "Changed", ["acc": .string(me), "list": ["eve@example.net"]])
        let owner = owner
        await waitUntil { await MainActor.run { env.blockedJIDs[owner]?.contains("eve@example.net") == true } }
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    /// a question still checked when the store locks is not put over the lock
    func testAQuestionBeingCheckedAtTheLockIsDropped() async throws {
        let (env, transport) = try await environment { _ in nil }
        let prompt = try XCTUnwrap(OMEMOPrompt(XMPPEvent(TackyEvent(module: "omemo", name: "FingerprintChanged", args: [
            "acc": .string(me), "jid": "ann@example.org", "device": 1, "fingerprint": "aa"
        ]))))
        let asked = Task { await env.noteOMEMOPrompt(prompt) }
        await waitUntil { !transport.calls("omemo", "trust_list").isEmpty }
        env.dropOMEMOPrompts()
        transport.answer(try XCTUnwrap(transport.last("omemo", "trust_list")?.token), [
            ["device": 1, "fingerprint": "aa", "trust": "compromised", "new_fingerprint": "bb", "active": true]
        ])
        await asked.value
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    // MARK: - Calls

    /// a new call reads the newest page; the older ones stay as they were read
    func testANewCallReadsTheNewestPageAlone() async throws {
        let rows = (1 ... 120).map { index -> JSONValue in
            [
                "timestamp": .number(Double(1_780_000_000_000_000 + index)), "id": .string("c\(index)"), "jid": "ann@example.org",
                "from_jid": "ann@example.org", "content": ["type": "call", "state": "missed", "direction": "in", "video": false, "duration_ms": 0]
            ]
        }
        let (env, transport) = try await environment { frame in
            guard frame.module == "calls", frame.method == "history" else { return .null }
            let before = frame.args["before"].isNull ? Int64.max : frame.args["before"].int64Value
            let page = rows.reversed().filter { $0["timestamp"].int64Value < before }
            return .array(Array(page.prefix(frame.args["limit"].intValue)))
        }
        let model = CallsListViewModel(appEnv: env)
        await model.activate()
        await model.loadMore()
        let held = model.items.count
        let pages = transport.calls("calls", "history").count
        XCTAssertEqual(pages, 2)
        XCTAssertEqual(held, 100)
        transport.emit("conn", "State", ["acc": .string(me), "state": "connected"])
        await waitUntil { transport.calls("calls", "history").count > pages }
        await settle()
        XCTAssertEqual(transport.calls("calls", "history").count, pages + 1)
        XCTAssertEqual(model.items.count, held)
    }
}
