import Foundation
import XCTest
@testable import AnotherIM

// What every suite here shares: a backend over `FakeTransport` (the twin of
// anotherim-web's `test/fake-transport.ts`), a runtime over the same, and two
// ways to wait that never sleep for long -- a 1 ms poll up to a deadline, and
// a short settle for "nothing happened" assertions.

/// A started backend and the transport it sends through.
func makeBackend() async throws -> (TackyBackend, FakeTransport) {
    let transport = FakeTransport()
    let backend = TackyBackend(transport: transport, logger: AppLogger())
    try await backend.start()
    return (backend, transport)
}

/// A started runtime and the transport it sends through.
func makeRuntime() async throws -> (XMPPRuntime, FakeTransport) {
    let transport = FakeTransport()
    let runtime = XMPPRuntime(logger: AppLogger(), transport: transport)
    try await runtime.start()
    return (runtime, transport)
}

/// Poll `condition` every millisecond until it holds or `timeout` passes;
/// a miss is recorded as a failure at the caller's line.
func waitUntil(
    timeout: Duration = .seconds(5),
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @escaping @Sendable () async -> Bool
) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
    XCTFail("the condition did not hold within \(timeout)", file: file, line: line)
}

/// Give every queued task a turn, so a "nothing was sent" assertion is
/// about something that had the chance to happen.
func settle() async {
    for _ in 0 ..< 8 {
        await Task.yield()
    }
    try? await Task.sleep(for: .milliseconds(5))
}

/// An RFC 3339 stamp with whole seconds, in UTC, as the backend spells `ts`.
func rfc3339(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter.string(from: date)
}

extension FakeTransport {
    /// Answer every request as it arrives with what `reply` returns for it;
    /// `nil` leaves that request pending. Notifies are passed over.
    func answerRequests(_ reply: @escaping @Sendable (SentFrame) -> JSONValue?) {
        onSend = { [weak self] frame in
            guard let self, let token = frame.token, let data = reply(frame) else { return }
            self.answer(token, data)
        }
    }

    /// `"module method"` of every frame sent, oldest first.
    var sentMethods: [String] {
        sent.map { "\($0.module) \($0.method)" }
    }
}

/// The account's sync store as libtacky 1.3 answers it (`sync list`, `set`,
/// `delete`, `get`), held in memory for a test: what the app keeps there
/// (drafts, pins, workspaces) is read back by key. `answer` takes the
/// store's frames and passes every other one to `other`.
final class FakeSyncStore: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: (value: String, ts: Int64)] = [:]
    private var clock: Int64 = 1_700_000_000_000_000

    init(_ seed: [String: String] = [:]) {
        for (key, value) in seed {
            clock += 1
            entries[key] = (value, clock)
        }
    }

    func value(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]?.value
    }

    /// The reply to a `sync` request, `nil` for any other frame.
    func reply(_ frame: FakeTransport.SentFrame) -> JSONValue? {
        guard frame.module == "sync" else { return nil }
        let key = frame.args["key"].stringValue
        lock.lock()
        defer { lock.unlock() }
        func entry(_ key: String) -> JSONValue {
            guard let held = entries[key] else {
                return ["ns": "shared", "key": .string(key), "exists": false, "ts": 0, "value": ""]
            }
            return ["ns": "shared", "key": .string(key), "exists": true, "ts": .number(Double(held.ts)), "value": .string(held.value)]
        }
        switch frame.method {
        case "list":
            let prefix = frame.args["prefix"].stringValue
            let rows = entries.keys.sorted().filter { $0.hasPrefix(prefix) }.map(entry)
            return ["entries": .array(rows), "more": false, "last": .string(entries.keys.sorted().last ?? "")]

        case "get":
            return entry(key)

        case "set":
            clock += 1
            entries[key] = (frame.args["value"].stringValue, clock)
            return entry(key)

        case "delete":
            entries[key] = nil
            clock += 1
            return ["ns": "shared", "key": .string(key), "exists": false, "deleted": true, "ts": .number(Double(clock)), "value": ""]

        default:
            return .null
        }
    }
}

extension FakeTransport {
    /// Answer the sync store's frames from `store`, and every other request
    /// with what `other` returns (`nil` leaves it pending).
    func answerRequests(store: FakeSyncStore, _ other: @escaping @Sendable (SentFrame) -> JSONValue? = { _ in nil }) {
        answerRequests { frame in store.reply(frame) ?? other(frame) }
    }
}
