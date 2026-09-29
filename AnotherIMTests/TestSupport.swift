import Foundation
import XCTest
@testable import AnotherIM

// What every suite here shares: a backend over `FakeTransport` (the twin of
// another-im-web's `test/fake-transport.ts`), a runtime over the same, and two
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
