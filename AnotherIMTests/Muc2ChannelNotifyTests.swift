@testable import AnotherIM
import XCTest

final class Muc2ChannelNotifyTests: XCTestCase {
    func testLevelsAndHatsInWords() {
        XCTAssertEqual(Muc2Level.shown("presence"), "all")
        XCTAssertEqual(Muc2Level.shown("mentions"), "mentions")
        XCTAssertEqual(Muc2Level.shown(nil), "none")
        XCTAssertEqual(Muc2Hat.title("https://ns.another.im/mux/hat/everyone"), "Everyone")
        XCTAssertEqual(Muc2Hat.title("https://club.example/hats#editors"), "editors")
    }

    @MainActor
    func testAChannelsLevelIsReadAndSetAsOurOwnChoice() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "mux subscriptions": return [["channel": "news.team@mux.example", "level": "presence", "origin": "default"]]
            case "mux set_subscription": return [["channel": "news.team@mux.example", "level": "mentions", "origin": "explicit"]]
            default: return .null
            }
        }
        let api = TackyAPI(backend: backend)
        let model = Muc2ChannelNotifyModel(owner: try BareJID("me@example.org"), room: "team@mux.example", channel: "news.team@mux.example", api: { api })
        await model.load()
        XCTAssertEqual(model.level, "all")
        XCTAssertFalse(model.isOwnChoice)
        await model.set("mentions")
        XCTAssertEqual(model.level, "mentions")
        XCTAssertEqual(model.source, "Your choice")
        XCTAssertEqual(transport.last("mux", "set_subscription")?.args["level"], "mentions")
    }
}
