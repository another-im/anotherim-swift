import XCTest
@testable import AnotherIM

/// "Remove" on one of the account's other devices (`omemo wipe_own_device`): never this one, which libtacky would
/// make anew, nor one no list names.
@MainActor
final class OMEMORemoveDeviceTests: XCTestCase {
    nonisolated private static let account = "ann@another.im"

    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var devices = [1, 2, 3]
        let succeeds: Bool
        let own: Int

        init(succeeds: Bool, own: Int) {
            self.succeeds = succeeds
            self.own = own
        }

        func reply(_ frame: FakeTransport.SentFrame) -> JSONValue {
            lock.withLock {
                switch "\(frame.module) \(frame.method)" {
                case "account list":
                    return [.string(account)]

                case "account get":
                    return ["jid": .string(account), "enabled": true]

                case "omemo device_id":
                    return .number(Double(own))

                case "omemo trust_list":
                    return .array(devices.map { device in
                        [
                            "jid": .string(account), "device": .number(Double(device)), "active": .bool(device != 3), "trust": "undecided",
                            "fingerprint": .string(String(repeating: String(format: "%08x", device), count: 8))
                        ]
                    })

                case "omemo wipe_own_device":
                    if succeeds { devices.removeAll { $0 == frame.args["device"].intValue } }
                    return ["device": .number(Double(own)), "ok": .bool(succeeds), "renewed": false, "results": []]

                default:
                    return .null
                }
            }
        }
    }

    private func model(succeeds: Bool = true, own: Int = 1, peer: String = account) async throws -> (OMEMODevicesModel, FakeTransport) {
        let transport = FakeTransport()
        let server = Server(succeeds: succeeds, own: own)
        transport.answerRequests { server.reply($0) }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = OMEMODevicesModel(env: env, owner: try BareJID(Self.account), peer: try BareJID(peer))
        await model.refresh()
        return (model, transport)
    }

    private func wiped(_ transport: FakeTransport) -> [Int] {
        transport.sent.filter { $0.module == "omemo" && $0.method == "wipe_own_device" }.map { $0.args["device"].intValue }
    }

    func testARemovedDeviceLeavesTheListAndTheReminderIsReadAgain() async throws {
        let (model, transport) = try await model()
        XCTAssertEqual(model.devices.map(\.id), [2, 3])
        let read = transport.sentMethods.filter { $0 == "verify undecided" }.count
        let removed = await model.removeOwnDevice(2)
        XCTAssertTrue(removed)
        XCTAssertEqual(wiped(transport), [2])
        XCTAssertEqual(model.devices.map(\.id), [3])
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(transport.sentMethods.filter { $0 == "verify undecided" }.count, read + 1)
    }

    func testADeviceTheServerKeptStays() async throws {
        let (model, _) = try await model(succeeds: false)
        let removed = await model.removeOwnDevice(2)
        XCTAssertFalse(removed)
        XCTAssertEqual(model.devices.map(\.id), [2, 3])
        XCTAssertFalse(model.isLoading)
    }

    func testOnlyAnotherDeviceOnTheListIsOffered() async throws {
        let (model, transport) = try await model()
        XCTAssertEqual(model.devices.filter(model.canRemove).map(\.id), [2])
        let this = await model.removeOwnDevice(1)
        XCTAssertFalse(this)
        XCTAssertEqual(wiped(transport), [])
    }

    func testNothingIsOfferedBeforeThisDeviceIsKnown() async throws {
        let (model, transport) = try await model(own: 0)
        XCTAssertEqual(model.devices.map(\.id), [1, 2, 3])
        XCTAssertEqual(model.devices.filter(model.canRemove), [])
        let removed = await model.removeOwnDevice(1)
        XCTAssertFalse(removed)
        XCTAssertEqual(wiped(transport), [])
    }

    func testAContactsDeviceIsNotOurs() async throws {
        let (model, transport) = try await model(peer: "maya@another.im")
        XCTAssertEqual(model.devices.filter(model.canRemove), [])
        let removed = await model.removeOwnDevice(2)
        XCTAssertFalse(removed)
        XCTAssertEqual(wiped(transport), [])
    }
}
