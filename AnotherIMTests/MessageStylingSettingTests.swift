import XCTest
@testable import AnotherIM

/// "Format text" lives in libtacky's `message_styling`, as anotherim-js keeps it; the device holds the
/// word only for the bubbles to read as they draw.
@MainActor
final class MessageStylingSettingTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MessageStyling.defaultsKey)
        super.tearDown()
    }

    private func environment(stored: String) async -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "setting get": .string(stored)
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        // the store's opening reads it
        await env.bootstrap()
        return (env, transport)
    }

    private func written(_ transport: FakeTransport) -> [String] {
        transport.calls("setting", "set").filter { $0.args["key"] == "message_styling" }.map { $0.args["value"].stringValue }
    }

    func testTheDevicesOldWordGoesToLibtackyOnce() async {
        UserDefaults.standard.set(false, forKey: MessageStyling.defaultsKey)
        let (env, transport) = await environment(stored: "")
        _ = env
        XCTAssertEqual(written(transport), ["0"])
        XCTAssertFalse(MessageStyling.isOn())
    }

    func testLibtackysWordIsWhatTheBubblesRead() async {
        let (env, transport) = await environment(stored: "0")
        _ = env
        XCTAssertFalse(MessageStyling.isOn())
        XCTAssertEqual(written(transport), [])

        transport.emit("setting", "Changed", ["key": "message_styling", "value": "1"])
        await waitUntil { MessageStyling.isOn() }
    }
}
