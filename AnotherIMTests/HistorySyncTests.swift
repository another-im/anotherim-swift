@testable import AnotherIM
import XCTest

@MainActor
final class HistorySyncTests: XCTestCase {
    private let me = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func status(verified: Int, outdated: [JSONValue] = [], pulling: Bool = false, unreadable: Int = 0) -> JSONValue {
        [
            "mode": "auto", "online": 1, "pulling": .bool(pulling), "unreadable": .number(Double(unreadable)),
            "verified": .number(Double(verified)), "outdated": .array(outdated)
        ]
    }

    func testTheLineSaysWhereItStands() async throws {
        let (backend, transport) = try await makeBackend()
        let answer = Locked<JSONValue>(status(verified: 0, unreadable: 3))
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("history", "status"):
                return answer.value

            case ("history", "devices"):
                let device: JSONValue = [
                    "device": 7, "label": "Laptop", "fingerprint": "ab",
                    "jid": "", "kept": 0, "pull": "none"
                ]
                return .array([device])

            default:
                return ""
            }
        }
        let sync = HistorySync(api: { TackyAPI(backend: backend) })
        XCTAssertNil(sync.on[me], "nothing until the switch is read")
        await sync.load(me)
        XCTAssertEqual(sync.on[me], true)
        XCTAssertEqual(sync.line(me), .verify)

        // a device still on libtacky 1.3: 1.5 shares nothing with it
        answer.value = status(verified: 1, outdated: [["device": 9, "jid": "me@example.org/old", "label": "Old phone"]])
        await sync.refresh(me)
        XCTAssertEqual(sync.line(me), .outdated(name: "Old phone"))

        answer.value = status(verified: 1, pulling: true)
        await sync.refresh(me)
        XCTAssertEqual(sync.line(me), .fetching(done: 0, total: 0))

        answer.value = status(verified: 1)
        await sync.refresh(me)
        XCTAssertEqual(sync.line(me), .current)

        await sync.set(me, on: false)
        XCTAssertEqual(transport.last("setting", "set")?.args["value"], "0")
        XCTAssertNil(sync.line(me))
    }

    func testProgressEventsInABurstAreOneReadAndOneMore() async throws {
        let (backend, transport) = try await makeBackend()
        let pulling = status(verified: 1, pulling: true)
        transport.answerRequests { frame in frame.method == "devices" ? .array([]) : frame.method == "status" ? pulling : "" }
        let sync = HistorySync(api: { TackyAPI(backend: backend) })
        await sync.load(me)
        for done in 1 ... 5 {
            sync.handle(XMPPEvent(TackyEvent(module: "history", name: "Progress", args: [
                "acc": "me@example.org", "done": .number(Double(done)), "total": 5
            ])))
        }
        await waitUntil { await MainActor.run { transport.calls("history", "status").count == 3 } }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(transport.calls("history", "status").count, 3)
        XCTAssertEqual(sync.progress[me]?.done, 5)
    }

    func testAChatIsAskedForAtMostOnceAMinute() async throws {
        let (backend, transport) = try await makeBackend()
        let sync = HistorySync(api: { TackyAPI(backend: backend) })
        let now = Date()
        sync.askChat(me, chat: "bob@example.org", now: now)
        sync.askChat(me, chat: "bob@example.org", now: now.addingTimeInterval(10))
        sync.askChat(me, chat: "bob@example.org", now: now.addingTimeInterval(61))
        await waitUntil { await MainActor.run { transport.calls("history", "ask").count == 2 } }
        XCTAssertEqual(transport.last("history", "ask")?.args["jid"], "bob@example.org")
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
