import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt calls drawn from fake data (`RebuildShotsCase`): a call ringing, one going on with its emoji, one
/// that failed, a video call waiting for the camera, and the calls list.
final class CallsShotsTests: RebuildShotsCase {
    override var area: String { "calls" }

    private let account = try! BareJID("ann@another.im") // swiftlint:disable:this force_try
    private let peer = try! BareJID("maya@another.im") // swiftlint:disable:this force_try

    private func setUp(_ transport: FakeTransport) async throws -> (AppEnvironment, CallsModel) {
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("callers.json")
        let calls = CallsModel(runtime: try env.xmppRuntime(), logger: AppLogger(), callKit: FakeCallKit(), callersURL: url)
        return (env, calls)
    }

    func testCallScreen() async throws {
        let (env, calls) = try await setUp(FakeTransport())
        var ringing = ActiveCall(id: "c1", account: account, peer: peer, name: "Maya Chen", direction: .incoming, video: false, state: .incoming)
        try shootAll("ringing", env: env) { CallScreen(calls: calls, call: ringing) }

        ringing.state = .connected
        ringing.connectedAt = Date().addingTimeInterval(-83)
        ringing.encryption = "omemo"
        ringing.trust = "trusted"
        ringing.sas = ["🐶", "🔑", "🌵", "🎸", "🚲", "🍋", "⚓️"].enumerated().map {
            CallSASEmoji(emoji: $1, name: ["dog", "key", "cactus", "guitar", "bicycle", "lemon", "anchor"][$0])
        }
        try shootAll("connected", env: env) { CallScreen(calls: calls, call: ringing) }

        var failed = ActiveCall(id: "c2", account: account, peer: peer, name: peer.rawValue, direction: .outgoing, video: false, state: .failed)
        failed.outcome = .failed
        failed.endReason = "no media path"
        try shootAll("failed", env: env, large: false) { CallScreen(calls: calls, call: failed) }

        let video = ActiveCall(id: "c3", account: account, peer: peer, name: "Maya Chen", direction: .outgoing, video: true, state: .ringing)
        try shootAll("video-waiting", env: env, large: false) { CallScreen(calls: calls, call: video) }
    }

    func testCallsList() async throws {
        let transport = FakeTransport()
        let now = Date().timeIntervalSince1970
        struct Logged {
            let peer: String, state: String, direction: String, video: Bool, millis: Double, ago: Double
        }
        let calls = [
            Logged(peer: "maya@another.im", state: "ended", direction: "out", video: false, millis: 125_000, ago: 600),
            Logged(peer: "sam@another.im", state: "missed", direction: "in", video: false, millis: 0, ago: 4000),
            Logged(peer: "jonas@another.im", state: "ended", direction: "in", video: true, millis: 42_000, ago: 90000),
            Logged(peer: "maya@another.im", state: "declined", direction: "out", video: true, millis: 0, ago: 95000),
            Logged(peer: "sam@another.im", state: "failed", direction: "out", video: false, millis: 0, ago: 400_000)
        ]
        let rows: [JSONValue] = calls.enumerated().map { index, call in
            [
                "id": .string("c\(index)"), "jid": .string(call.peer), "timestamp": .number((now - call.ago) * 1_000_000),
                "is_outgoing": .bool(call.direction == "out"),
                "content": [
                    "type": "call", "state": .string(call.state), "direction": .string(call.direction),
                    "video": .bool(call.video), "duration_ms": .number(call.millis), "sid": "s"
                ]
            ]
        }
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return ["ann@another.im"]
            case "account get": return ["jid": "ann@another.im", "enabled": true]
            case "calls history": return .array(rows)
            case "roster get": return [["jid": "maya@another.im", "name": "Maya Chen"], ["jid": "sam@another.im", "name": "Sam Rivera"]]
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        _ = try? await env.reloadAccounts()
        let list = CallsListViewModel(appEnv: env)
        await list.activate()
        try shootAll("list", env: env) { NavigationStack { CallsListScreen(viewModel: list, isActive: false) } }
    }
}
