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

// MARK: - The fake

/// A transport with nothing behind it: the frames the app sends are kept for
/// a test to read, and the test plays replies and events back with
/// `answer`, `fail` and `emit`. Used by `TackyBackend` under XCTest.
final class FakeTransport: TackyTransport, @unchecked Sendable {
    struct SentFrame: Equatable, Sendable {
        let module: String
        let method: String
        let args: JSONValue
        /// `nil` for a notify.
        let token: JSONValue?
        let raw: String
    }

    private let lock = NSLock()
    private var sink: (@Sendable (String) -> Void)?
    private var frames: [SentFrame] = []
    private var raw: [String] = []
    /// Called on every send, for a test that answers as the frame arrives.
    var onSend: (@Sendable (SentFrame) -> Void)?

    init() {}

    func start(sink: @escaping @Sendable (String) -> Void) throws {
        lock.lock()
        self.sink = sink
        lock.unlock()
    }

    func send(_ frame: String) {
        let parsed = (try? JSONValue.parse(frame)) ?? .null
        let sent = SentFrame(
            module: parsed[0].stringValue,
            method: parsed[1].stringValue,
            args: parsed[2],
            token: parsed.arrayValue.count > 3 ? Optional(parsed[3]) : nil,
            raw: frame
        )
        lock.lock()
        frames.append(sent)
        raw.append(frame)
        let onSend = self.onSend
        lock.unlock()
        onSend?(sent)
    }

    func stop() {
        lock.lock()
        sink = nil
        lock.unlock()
    }

    /// Every frame sent so far, oldest first.
    var sent: [SentFrame] {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }

    /// The frames of one method, oldest first.
    func calls(_ module: String, _ method: String) -> [SentFrame] {
        sent.filter { $0.module == module && $0.method == method }
    }

    /// The newest request of one method, if any was sent.
    func last(_ module: String, _ method: String) -> SentFrame? {
        calls(module, method).last
    }

    func clear() {
        lock.lock()
        frames.removeAll()
        raw.removeAll()
        lock.unlock()
    }

    /// Deliver a raw frame as the backend would.
    func deliver(_ frame: String) {
        lock.lock()
        let sink = self.sink
        lock.unlock()
        sink?(frame)
    }

    /// Answer a request.
    func answer(_ token: JSONValue, _ data: JSONValue) {
        deliver(JSONValue.array([.string("result"), token, data]).serialized())
    }

    /// Refuse a request.
    func fail(_ token: JSONValue, _ message: String) {
        deliver(JSONValue.array([.string("error"), token, .string(message)]).serialized())
    }

    /// Emit an event; `name` bare or bracketed, as the backend spells it.
    func emit(_ module: String, _ name: String, _ args: TackyArgs = [:]) {
        deliver(JSONValue.array([.string("event"), .string(module), .string(name), .object(args)]).serialized())
    }
}
