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
}
