import Foundation
import XCTest
@testable import AnotherIM

// For the live clients (`AnotherIM/Live`): an environment over a
// `FakeTransport` whose requests are answered from a table the test fills,
// `null` for the rest, so nothing waits; the test reads back what was sent.

/// What the backend answers, by `"module method"`; a refused method fails.
final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var table: [String: @Sendable (FakeTransport.SentFrame) -> JSONValue] = [:]
    private var refused: [String: String] = [:]

    subscript(_ method: String) -> JSONValue? {
        get { nil }
        set { set(method) { _ in newValue ?? .null } }
    }

    /// An answer that reads the request.
    func set(_ method: String, _ answer: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue) {
        lock.withLock { table[method] = answer }
    }

    func refuse(_ method: String, _ message: String = "refused") {
        lock.withLock { refused[method] = message }
    }

    fileprivate func reply(_ frame: FakeTransport.SentFrame) -> Result<JSONValue, Refusal> {
        let method = "\(frame.module) \(frame.method)"
        return lock.withLock {
            if let message = refused[method] { return .failure(Refusal(message: message)) }
            return .success(table[method]?(frame) ?? .null)
        }
    }

    fileprivate struct Refusal: Error {
        let message: String
    }
}

/// A started environment over a fake backend, with `accounts` signed in and
/// enabled; `presence` stands for the system's sheet and K2.
@MainActor
func liveEnvironment(
    accounts: [String] = ["me@example.org"], _ answers: Answers = Answers(), presence: PresenceKeys = .system
) async throws -> (AppEnvironment, FakeTransport, Answers) {
    let transport = FakeTransport()
    answers["account list"] = .array(accounts.map(JSONValue.string))
    answers.set("account get") { frame in
        .object(["jid": frame.args["acc"], "enabled": .bool(true)])
    }
    transport.onSend = { [weak transport] frame in
        guard let transport, let token = frame.token else { return }
        switch answers.reply(frame) {
        case .success(let data): transport.answer(token, data)
        case .failure(let refusal): transport.fail(token, refusal.message)
        }
    }
    let env = AppEnvironment.makeForTesting(transport: transport, presence: presence)
    try await env.xmppRuntime().start()
    _ = try await env.reloadAccounts()
    return (env, transport, answers)
}

extension FakeTransport {
    /// The arguments of the newest frame of a method, `null` when none went.
    func args(_ module: String, _ method: String) -> JSONValue {
        last(module, method)?.args ?? .null
    }

    /// Emit an event for an account, the way the backend tags them.
    func emit(_ module: String, _ name: String, acc: String, _ args: TackyArgs = [:]) {
        var args = args
        args["acc"] = .string(acc)
        emit(module, name, args)
    }
}

/// Everything a stream yields, from now until `stop` (a cancelled
/// iteration would end the stream, so one task reads it all).
@MainActor
final class Collected<Value: Sendable> {
    private(set) var values: [Value] = []
    private var task: Task<Void, Never>?

    init(_ stream: AsyncStream<Value>) {
        task = Task { @MainActor [weak self] in
            for await value in stream { self?.values.append(value) }
        }
    }

    func stop() { task?.cancel() }
}

/// The person at the device, as `PresenceKeys` asks for them: a passcode or
/// none, the sheet confirmed or declined, K2 in memory.
@MainActor
final class StandInPerson {
    var available = true
    var hardware = false
    var refusal: Error?
    var key: Data?
    private(set) var prompts = 0

    var keys: PresenceKeys {
        PresenceKeys(
            isAvailable: { self.available },
            hasBiometrics: { false },
            isHardwareBacked: { self.hardware },
            authenticate: { _, _, _ in
                self.prompts += 1
                if let refusal = self.refusal { throw refusal }
            },
            load: { _ in self.key },
            loadOrCreate: { _ in
                let made = self.key ?? Data(repeating: 0x42, count: 32)
                self.key = made
                return made
            },
            reset: { self.key = nil }
        )
    }
}
