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
}
