import XCTest
@testable import AnotherIM

/// "Set all keys to …?" sets the keys the question named, taken as it showed (the owner, 2026-12-11): a key that
/// came after it keeps its state, one whose key changed is skipped, the refused follow the choice.
@MainActor
final class OMEMOSetAllTests: XCTestCase {
    nonisolated private static let account = "ann@another.im"
    nonisolated private static let peer = "maya@another.im"

    private final class Keys: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [JSONValue] = []
        var rows: [JSONValue] {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    nonisolated private static func row(_ device: Int, trust: String, fingerprint: String? = nil) -> JSONValue {
        [
            "jid": .string(peer), "device": .number(Double(device)), "active": true, "trust": .string(trust),
            "fingerprint": .string(fingerprint ?? String(repeating: String(format: "%08x", device), count: 8))
        ]
    }

    private func model(_ keys: Keys) async throws -> (OMEMODevicesModel, FakeTransport) {
        let transport = FakeTransport()
        let account = Self.account
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "omemo trust_list": return .array(keys.rows)
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = OMEMODevicesModel(env: env, owner: try BareJID(account), peer: try BareJID(Self.peer))
        await model.refresh()
        return (model, transport)
    }

    private func trusted(_ transport: FakeTransport) -> [Int] {
        transport.sent.filter { $0.module == "omemo" && $0.method == "trust" }.map { $0.args["device"].intValue }.sorted()
    }

    func testAKeyThatCameAfterTheQuestionKeepsItsState() async throws {
        let keys = Keys()
        keys.rows = [Self.row(1, trust: "undecided"), Self.row(2, trust: "undecided")]
        let (model, transport) = try await model(keys)
        let plan = model.setAllPlan(.accepted)
        XCTAssertEqual(plan.plain.map(\.id), [1, 2])

        keys.rows.append(Self.row(3, trust: "undecided"))
        await model.refresh()
        XCTAssertEqual(model.devices.count, 3)
        await model.setAllLevel(plan, withRefused: false)
        XCTAssertEqual(trusted(transport), [1, 2], "the late key was not on the list the question showed")
    }

    func testAKeyThatChangedSinceTheQuestionIsSkipped() async throws {
        let keys = Keys()
        keys.rows = [Self.row(1, trust: "undecided"), Self.row(2, trust: "undecided")]
        let (model, transport) = try await model(keys)
        let plan = model.setAllPlan(.verified)

        keys.rows = [Self.row(1, trust: "undecided"), Self.row(2, trust: "undecided", fingerprint: String(repeating: "deadbeef", count: 8))]
        await model.refresh()
        await model.setAllLevel(plan, withRefused: false)
        XCTAssertEqual(trusted(transport), [1])
    }

    func testAKeyThatChangedUnderTheTapIsNotTrustedAndIsReadAgain() async throws {
        let keys = Keys()
        keys.rows = [Self.row(1, trust: "undecided")]
        let (model, transport) = try await model(keys)
        let shown = try XCTUnwrap(model.devices.first)
        let answers = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard frame.module == "omemo", frame.method == "trust", let token = frame.token else {
                answers?(frame)
                return
            }
            keys.rows = [Self.row(1, trust: "undecided", fingerprint: String(repeating: "deadbeef", count: 8))]
            transport?.fail(token, "maya@another.im/1 now has another key than the one shown")
        }
        let taken = await model.setLevel(shown, .verified)
        XCTAssertFalse(taken)
        XCTAssertEqual(transport.last("omemo", "trust")?.args["fingerprint"].stringValue, shown.fingerprint)
        XCTAssertEqual(model.devices.first?.fingerprint, String(repeating: "deadbeef", count: 8))
    }

    func testTheRefusedFollowTheChoice() async throws {
        let keys = Keys()
        keys.rows = [Self.row(1, trust: "undecided"), Self.row(2, trust: "untrusted")]
        let (model, transport) = try await model(keys)
        let plan = model.setAllPlan(.accepted)
        XCTAssertEqual(plan.plain.map(\.id), [1])
        XCTAssertEqual(plan.refused.map(\.id), [2])

        await model.setAllLevel(plan, withRefused: false)
        XCTAssertEqual(trusted(transport), [1])
        await model.setAllLevel(plan, withRefused: true)
        XCTAssertEqual(trusted(transport), [1, 1, 2])
        XCTAssertTrue(model.setAllPlan(.untrusted).refused.isEmpty, "Not trusted asks nothing about the refused")
    }
}
