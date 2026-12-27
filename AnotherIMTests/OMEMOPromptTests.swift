import Foundation
import XCTest
@testable import AnotherIM

/// The OMEMO key questions (Features/OMEMOPrompts): read off `omemo
/// NewDevice` and `FingerprintChanged`, checked against the trust list,
/// one per device and one at a time, and answered with `omemo trust` or
/// `accept_identity`.
@MainActor
final class OMEMOPromptTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private nonisolated static let fingerprint = String(repeating: "ab", count: 32)
    private nonisolated static let changed = String(repeating: "cd", count: 32)

    private func event(_ name: String, _ args: TackyArgs) -> XMPPEvent {
        var all = args
        all["acc"] = "me@example.org"
        return XMPPEvent(TackyEvent(module: "omemo", name: name, args: .object(all)))
    }

    private func newDevice(_ jid: String, _ device: Int, own: Bool = false) -> OMEMOPrompt? {
        OMEMOPrompt(event("NewDevice", [
            "jid": .string(jid), "device": .number(Double(device)), "fingerprint": .string(Self.fingerprint),
            "own": .bool(own), "profiles": ["v2"]
        ]))
    }

    /// An environment whose trust lists are `rows(jid)`.
    private func makeEnv(rows: @escaping @Sendable (String) -> [JSONValue]) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("omemo", "trust_list"): .array(rows(frame.args["jid"].stringValue))
            case ("omemo", "accept_identity"), ("omemo", "trust"): .string("")
            default: nil
            }
        }
        return (env, transport)
    }

    private nonisolated static func row(_ device: Int, trust: String = "undecided", newFingerprint: String = "", online: Bool = false) -> JSONValue {
        [
            "device": .number(Double(device)), "fingerprint": .string(Self.fingerprint), "trust": .string(trust),
            "new_fingerprint": .string(newFingerprint), "active": true, "online": .bool(online)
        ]
    }

    func testTheEventsAskTheirQuestions() {
        let new = newDevice("Ann@example.org", 7, own: false)
        XCTAssertEqual(new?.kind, .newDevice(own: false))
        XCTAssertEqual(new?.jid, "ann@example.org")
        XCTAssertEqual(new?.device, 7)
        XCTAssertEqual(new?.fingerprint, Self.fingerprint)
        XCTAssertEqual(newDevice("me@example.org", 9, own: true)?.isOwnDevice, true)

        let key = OMEMOPrompt(event("FingerprintChanged", ["jid": "ann@example.org", "device": 7, "fingerprint": .string(Self.changed)]))
        XCTAssertEqual(key?.kind, .keyChanged)
        XCTAssertEqual(key?.fingerprint, Self.changed)
        XCTAssertEqual(key?.id, new?.id, "one question per device")
        XCTAssertNil(OMEMOPrompt(event("TrustChanged", ["jid": "ann@example.org", "device": 7, "state": "trusted"])))
    }

    func testOneAtATimeOncePerDeviceAndOnlyWhatStillWaits() async throws {
        let (env, transport) = try await makeEnv { jid in
            jid == "ann@example.org" ? [Self.row(1), Self.row(2), Self.row(3, trust: "blind")] : []
        }
        for device in [1, 2, 1, 3] {
            await env.noteOMEMOPrompt(try XCTUnwrap(newDevice("ann@example.org", device)))
        }
        XCTAssertEqual(env.pendingOMEMOPrompt?.device, 1)
        XCTAssertEqual(env.omemoPromptQueue.map(\.device), [2], "the second 1 is the first one's; 3 is taken by blind trust")

        try await env.answerOMEMOPrompt(.blind)
        let trust = try XCTUnwrap(transport.last("omemo", "trust"))
        XCTAssertEqual(trust.args["device"].intValue, 1)
        XCTAssertEqual(trust.args["state"].stringValue, "trusted")
        XCTAssertEqual(trust.args["blind"].intValue, 1)
        XCTAssertEqual(trust.args["fingerprint"].stringValue, Self.fingerprint)
        XCTAssertEqual(env.pendingOMEMOPrompt?.device, 2)

        try await env.answerOMEMOPrompt(.later)
        XCTAssertNil(env.pendingOMEMOPrompt)
        XCTAssertEqual(transport.calls("omemo", "trust").count, 1, "Later sends nothing")
    }

    func testAKeyChangeTheUserMustAcceptIsAcceptedAsListed() async throws {
        let (env, transport) = try await makeEnv { _ in
            [Self.row(1, trust: "compromised", newFingerprint: Self.changed), Self.row(2)]
        }
        // Blind trust took device 2's new key by itself: nothing to ask.
        await env.noteOMEMOPrompt(try XCTUnwrap(OMEMOPrompt(event("FingerprintChanged", ["jid": "ann@example.org", "device": 2, "fingerprint": .string(Self.changed)]))))
        XCTAssertNil(env.pendingOMEMOPrompt)

        await env.noteOMEMOPrompt(try XCTUnwrap(OMEMOPrompt(event("FingerprintChanged", ["jid": "ann@example.org", "device": 1]))))
        XCTAssertEqual(env.pendingOMEMOPrompt?.fingerprint, Self.changed, "the key is the trust list's")
        try await env.answerOMEMOPrompt(.acceptKey)
        let accept = try XCTUnwrap(transport.last("omemo", "accept_identity"))
        XCTAssertEqual(accept.args["fingerprint"].stringValue, Self.changed)
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    func testAKeyReplacedUnderTheQuestionTakesNoAnswerAndIsShown() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let replaced = Locked(false)
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("omemo", "trust") where !replaced.value:
                replaced.value = true
                transport?.fail(token, "ann@example.org/1 now has another key than the one shown")

            case ("omemo", "trust_list"):
                let key = replaced.value ? Self.changed : Self.fingerprint
                transport?.answer(token, [["device": 1, "fingerprint": .string(key), "trust": "undecided", "active": true]])

            default:
                transport?.answer(token, .string(""))
            }
        }
        await env.noteOMEMOPrompt(try XCTUnwrap(newDevice("ann@example.org", 1)))
        do {
            try await env.answerOMEMOPrompt(.verified)
            XCTFail("the answer was for the old key")
        } catch {
            XCTAssertEqual(XMPPError.from(error).message, "The device changed its key. Check the new one")
        }
        XCTAssertEqual(env.pendingOMEMOPrompt?.fingerprint, Self.changed)

        try await env.answerOMEMOPrompt(.verified)
        XCTAssertEqual(transport.last("omemo", "trust")?.args["fingerprint"].stringValue, Self.changed)
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    func testAnOwnDeviceIsAskedAboutOnlyWhileOnline() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("omemo", "trust_list"): .array([Self.row(7), Self.row(9)])
            case ("verify", "undecided"): .array([Self.row(7, online: false), Self.row(9, online: true)])
            default: nil
            }
        }
        for device in [7, 9] {
            let prompt = try XCTUnwrap(newDevice("me@example.org", device, own: true))
            await env.noteOMEMOPrompt(prompt)
        }
        XCTAssertEqual(env.pendingOMEMOPrompt?.device, 9, "the device that is away waits in the devices list")
        try await env.answerOMEMOPrompt(.later)
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    /// each environment is a launch of the app over the same defaults
    func testLaterIsKeptAcrossALaunchUntilTheKeyIsAnother() async throws {
        let suite = "OMEMOPromptTests.later"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.removePersistentDomain(forName: suite)
        let (first, _) = try await makeEnv { _ in [Self.row(1), Self.row(2)] }
        first.omemoLater = OMEMOLater(defaults: defaults)
        let prompt = try XCTUnwrap(newDevice("ann@example.org", 1))
        await first.noteOMEMOPrompt(prompt)
        try await first.answerOMEMOPrompt(.later)
        await first.noteOMEMOPrompt(prompt)
        XCTAssertNil(first.pendingOMEMOPrompt, "the pull after a return from the background")
        XCTAssertFalse("\(defaults.stringArray(forKey: OMEMOLater.key) ?? [])".contains("ann"), "who is written to is not kept readable")

        let key = Locked(Self.fingerprint)
        let (second, _) = try await makeEnv { _ in
            [["device": 1, "fingerprint": .string(key.value), "trust": "undecided", "active": true], Self.row(2)]
        }
        second.omemoLater = OMEMOLater(defaults: defaults)
        await second.noteOMEMOPrompt(prompt)
        XCTAssertNil(second.pendingOMEMOPrompt)
        await second.noteOMEMOPrompt(try XCTUnwrap(newDevice("ann@example.org", 2)))
        XCTAssertEqual(second.pendingOMEMOPrompt?.device, 2, "another device asks for itself")
        try await second.answerOMEMOPrompt(.later)

        key.value = Self.changed
        await second.noteOMEMOPrompt(prompt)
        XCTAssertEqual(second.pendingOMEMOPrompt?.fingerprint, Self.changed, "another key is another question")
    }

    func testAChangedKeyPutOffIsNotAskedAgain() async throws {
        let (env, _) = try await makeEnv { _ in [Self.row(1, trust: "compromised", newFingerprint: Self.changed)] }
        let prompt = try XCTUnwrap(OMEMOPrompt(event("FingerprintChanged", ["jid": "ann@example.org", "device": 1])))
        await env.noteOMEMOPrompt(prompt)
        try await env.answerOMEMOPrompt(.later)
        await env.noteOMEMOPrompt(prompt)
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    func testAComparisonStartedIsNotLater() async throws {
        let (env, _) = try await makeEnv { _ in [Self.row(1)] }
        let prompt = try XCTUnwrap(newDevice("ann@example.org", 1))
        await env.noteOMEMOPrompt(prompt)
        try await env.answerOMEMOPrompt(.comparing)
        XCTAssertNil(env.pendingOMEMOPrompt)
        await env.noteOMEMOPrompt(prompt)
        XCTAssertNotNil(env.pendingOMEMOPrompt)
    }

    func testADeviceDecidedElsewhereLeavesTheSheet() async throws {
        let decided = Locked(false)
        let (env, _) = try await makeEnv { _ in [Self.row(1, trust: decided.value ? "trusted" : "undecided")] }
        await env.noteOMEMOPrompt(try XCTUnwrap(newDevice("ann@example.org", 1)))
        XCTAssertNotNil(env.pendingOMEMOPrompt)
        decided.value = true
        await env.recheckOMEMOPrompt(account: owner, jid: "ann@example.org")
        XCTAssertNil(env.pendingOMEMOPrompt)
    }

    func testTheStoreLockedDropsEveryQuestion() async throws {
        let (env, _) = try await makeEnv { _ in [Self.row(1), Self.row(2)] }
        await env.noteOMEMOPrompt(try XCTUnwrap(newDevice("ann@example.org", 1)))
        await env.noteOMEMOPrompt(try XCTUnwrap(newDevice("ann@example.org", 2)))
        env.dropOMEMOPrompts()
        XCTAssertNil(env.pendingOMEMOPrompt)
        XCTAssertTrue(env.omemoPromptQueue.isEmpty)
    }
}

/// A value the trust list reads while the test changes it.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
