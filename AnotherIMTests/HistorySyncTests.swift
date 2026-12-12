@testable import AnotherIM
import XCTest

@MainActor
final class HistorySyncTests: XCTestCase {
    private let me = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func asked(_ device: Int, label: String = "Laptop") -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "history", name: "<Asked>", args: [
            "acc": "me@example.org", "device": .number(Double(device)), "label": .string(label), "fingerprint": "abcd ef01 2345 6789"
        ]))
    }

    private func status(verified: Int, waiting: [Int] = [], pulling: Bool = false, unreadable: Int = 0) -> JSONValue {
        [
            "mode": "ask", "online": 1, "pulling": .bool(pulling), "unreadable": .number(Double(unreadable)),
            "verified": .number(Double(verified)), "waiting": .array(waiting.map { .number(Double($0)) })
        ]
    }

    func testTheQuestionWaitsForTheUnlockAndAllowsOnlyAfterIt() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { _ in "" }
        var confirmed = false
        let sync = HistorySync(api: { TackyAPI(backend: backend) }, confirm: { _ in confirmed })
        sync.handle(asked(7))
        sync.handle(asked(7))
        XCTAssertEqual(sync.queue.count, 1)
        XCTAssertEqual(sync.pending?.name, "Laptop")

        await sync.allow()
        XCTAssertNil(transport.last("history", "allow"))
        XCTAssertEqual(sync.pending?.device, 7)
        XCTAssertFalse(sync.notice.isEmpty)

        confirmed = true
        await sync.allow()
        XCTAssertEqual(transport.last("history", "allow")?.args["device"], 7)
        XCTAssertNil(sync.pending)

        sync.handle(asked(8, label: ""))
        XCTAssertEqual(sync.pending?.name, "Device 8")
        sync.later()
        XCTAssertNil(sync.pending)
        XCTAssertNil(transport.last("history", "deny"))
    }

    func testAnAllowOrARefusalThatFailsKeepsTheQuestionAndSaysWhy() async throws {
        let (backend, transport) = try await makeBackend()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "no route")
        }
        let sync = HistorySync(api: { TackyAPI(backend: backend) }, confirm: { _ in true })
        sync.handle(asked(7))

        await sync.allow()
        XCTAssertNotNil(transport.last("history", "allow"))
        XCTAssertEqual(sync.pending?.device, 7)
        XCTAssertFalse(sync.notice.isEmpty)

        await sync.deny()
        XCTAssertNotNil(transport.last("history", "deny"))
        XCTAssertEqual(sync.pending?.device, 7)
        XCTAssertFalse(sync.notice.isEmpty)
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
                    "device": 7, "label": "Laptop", "fingerprint": "ab", "allowed": "ask",
                    "asked": false, "jid": "", "kept": 0, "pull": "none", "waiting": true
                ]
                return .array([device])

            default:
                return ""
            }
        }
        let sync = HistorySync(api: { TackyAPI(backend: backend) }, confirm: { _ in true })
        XCTAssertNil(sync.summary(me), "nothing until the switch is read")
        await sync.load(me)
        XCTAssertEqual(sync.on[me], true)
        XCTAssertEqual(sync.line(me), .verify)
        XCTAssertEqual(sync.summary(me), String(localized: "History.summary.devices", defaultValue: "On · \(0) of \(1)"))

        answer.value = status(verified: 1, waiting: [7])
        await sync.refresh(me)
        XCTAssertEqual(sync.line(me), .waiting(name: "Laptop"))

        answer.value = status(verified: 1, pulling: true)
        await sync.refresh(me)
        XCTAssertEqual(sync.line(me), .fetching(done: 0, total: 0))

        answer.value = status(verified: 1)
        await sync.refresh(me)
        XCTAssertEqual(sync.line(me), .current)

        await sync.set(me, on: false)
        XCTAssertEqual(transport.last("setting", "set")?.args["value"], "0")
        XCTAssertNil(sync.line(me))
        XCTAssertEqual(sync.summary(me), String(localized: "History.summary.off", defaultValue: "Off"))
    }

    func testProgressEventsInABurstAreOneReadAndOneMore() async throws {
        let (backend, transport) = try await makeBackend()
        let pulling = status(verified: 1, pulling: true)
        transport.answerRequests { frame in frame.method == "devices" ? .array([]) : frame.method == "status" ? pulling : "" }
        let sync = HistorySync(api: { TackyAPI(backend: backend) }, confirm: { _ in true })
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
        let sync = HistorySync(api: { TackyAPI(backend: backend) }, confirm: { _ in true })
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
