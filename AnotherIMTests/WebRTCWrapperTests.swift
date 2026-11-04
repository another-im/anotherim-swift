import AVFoundation
import Foundation
@preconcurrency import WebRTC
import XCTest
@testable import AnotherIM

/// Everything two wrappers said, by the handle of the peer that said it.
private final class HostLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(pc: String, event: WebRTCWrapper.Event)] = []

    func add(_ pc: String, _ event: WebRTCWrapper.Event) {
        lock.withLock { entries.append((pc, event)) }
    }

    /// The `host` events of `pc` of one type, their fields.
    func host(_ pc: String, _ type: String) -> [TackyArgs] {
        lock.withLock {
            entries.compactMap { entry in
                guard entry.pc == pc, case .host(_, let kind, let fields) = entry.event, kind == type else { return nil }
                return fields
            }
        }
    }

    func count(_ pc: String, where test: @escaping (WebRTCWrapper.Event) -> Bool) -> Int {
        lock.withLock { entries.filter { $0.pc == pc && test($0.event) }.count }
    }
}

/// Hand what one wrapper says to the other as the backend would: its
/// description and its candidates become the other's remote ones.
private func relay(_ from: WebRTCWrapper, _ fromPC: String, to other: WebRTCWrapper, _ toPC: String, log: HostLog) -> Task<Void, Never> {
    Task {
        for await event in await from.events {
            log.add(fromPC, event)
            guard case .host(_, let type, let fields) = event else { continue }
            if type == "localDescription" {
                await other.handle(MediaHostCommand(op: "setRemoteDescription", pc: toPC, args: .object(fields)))
                // No type: whatever fits, which is an answer to the offer just in.
                if fields["sdpType"] == "offer" {
                    await other.handle(MediaHostCommand(op: "setLocalDescription", pc: toPC, args: [:]))
                }
            } else if type == "iceCandidate" {
                await other.handle(MediaHostCommand(op: "addRemoteCandidate", pc: toPC, args: .object(fields)))
            }
        }
    }
}

/// `WebRTCWrapper`, the app's half of the backend's `host` media: two
/// wrappers in this process negotiate with each other through the same
/// commands the backend sends (offer, answer, candidates queued until the
/// description), connect over loopback and report it; the commands that
/// name what is not there are refused in the backend's terms. No camera and
/// no microphone capture: the simulator has neither, so the camera's
/// refusal is what is checked.
@MainActor
final class WebRTCWrapperTests: XCTestCase {
    private func command(_ op: String, _ pc: String, _ args: [String: JSONValue] = [:]) -> MediaHostCommand {
        MediaHostCommand(op: op, pc: pc, args: .object(args))
    }

    func testTwoPeersNegotiateConnectAndReportTheirTracks() async throws {
        let caller = WebRTCWrapper(registry: VideoRendererRegistry())
        let callee = WebRTCWrapper(registry: VideoRendererRegistry())
        let log = HostLog()
        let relays = [relay(caller, "a", to: callee, "b", log: log), relay(callee, "b", to: caller, "a", log: log)]
        defer { relays.forEach { $0.cancel() } }

        await caller.handle(command("createPeer", "a", ["iceServers": ["stun:127.0.0.1:3478", "turn:user%40x:secret@127.0.0.1:3478?transport=udp"]]))
        await callee.handle(command("createPeer", "b"))
        await caller.handle(command("addTrack", "a", ["track": "a0", "kind": "audio", "direction": "sendrecv"]))
        await caller.handle(command("addTrack", "a", ["track": "v0", "kind": "video", "direction": "recvonly"]))
        await caller.handle(command("attachAudio", "a", ["track": "a0"]))
        await caller.setMuted(true)
        await caller.handle(command("setLocalDescription", "a", ["sdpType": "offer"]))
        await waitUntil { !log.host("a", "localDescription").isEmpty }
        XCTAssertEqual(log.host("a", "localDescription").first?["sdpType"], "offer")

        await waitUntil { !log.host("b", "localDescription").isEmpty }
        XCTAssertEqual(log.host("b", "localDescription").first?["sdpType"], "answer")

        await waitUntil(timeout: .seconds(20)) {
            log.host("a", "connectionState").contains { $0["state"] == "connected" }
                && log.host("b", "connectionState").contains { $0["state"] == "connected" }
        }
        XCTAssertFalse(log.host("a", "iceCandidate").isEmpty)
        XCTAssertFalse(log.host("a", "gatheringState").isEmpty)
        await waitUntil { log.count("a") { if case .diagnostic = $0 { return true } else { return false } } >= 1 }
        await waitUntil { log.host("b", "track").contains { $0["kind"] == "audio" } }
        let track = try XCTUnwrap(log.host("b", "track").first?["track"]?.stringValue)
        XCTAssertTrue(track.hasPrefix("remote:"))

        await callee.handle(command("attachVideoReceiver", "b", ["track": "remote:none"]))
        await caller.setMuted(false)
        await caller.handle(command("setLocalDescription", "a", ["sdpType": "offer", "iceRestart": true]))
        await waitUntil { log.host("a", "localDescription").count == 2 }

        await caller.handle(command("close", "a"))
        await callee.closeAll()
    }

    func testCommandsForWhatIsNotThereAreRefusedInTheBackendsTerms() async throws {
        let wrapper = WebRTCWrapper(registry: VideoRendererRegistry())
        let log = HostLog()
        let reader = Task {
            for await event in await wrapper.events { log.add("x", event) }
        }
        defer { reader.cancel() }
        @Sendable func errors(_ op: String) -> [TackyArgs] { log.host("x", "error").filter { $0["op"]?.stringValue == op } }

        for op in ["setLocalDescription", "setRemoteDescription", "addRemoteCandidate", "attachAudio", "attachVideoSender",
                   "attachVideoReceiver", "setVideoEnabled", "addTrack", "closePeer", "selectDevice"] {
            await wrapper.handle(command(op, "nobody"))
        }
        await wrapper.handle(command("createPeer", "x"))
        await wrapper.handle(command("createPeer", "x"))
        await wrapper.handle(command("attachAudio", "x", ["track": "a0"]))
        await wrapper.handle(command("attachVideoSender", "x", ["track": "v0"]))
        await wrapper.handle(command("attachVideoReceiver", "x", ["track": "v0"]))
        await waitUntil { log.host("x", "error").count == 3 }
        XCTAssertEqual(errors("attachAudio").first?["fatal"], .number(1), "no audio: the call cannot go on")
        XCTAssertEqual(errors("attachVideoSender").first?["fatal"], .number(0))
        XCTAssertEqual(errors("attachVideoReceiver").first?["fatal"], .number(0))

        await wrapper.handle(command("setRemoteDescription", "x", ["sdpType": "rollback", "sdp": ""]))
        await waitUntil { errors("setRemoteDescription").count == 1 }
        XCTAssertEqual(errors("setRemoteDescription").first?["fatal"], .number(0))
        await wrapper.handle(command("setRemoteDescription", "x", ["sdpType": "offer", "sdp": "not sdp"]))
        await waitUntil { errors("setRemoteDescription").count == 2 }
        XCTAssertEqual(errors("setRemoteDescription").last?["fatal"], .number(1), "an offer we cannot read ends the call")
        await wrapper.handle(command("setRemoteDescription", "x", ["sdpType": "pranswer", "sdp": "not sdp"]))
        await waitUntil { errors("setRemoteDescription").count == 3 }

        await wrapper.handle(command("addRemoteCandidate", "x", ["candidate": ""]))
        await wrapper.handle(command("addRemoteCandidate", "x", ["candidate": "candidate:1 1 udp 1 127.0.0.1 9 typ host", "mid": "0"]))
        XCTAssertEqual(errors("addRemoteCandidate").count, 0, "queued until a description is in")

        await wrapper.handle(command("group", "x"))
        await wrapper.handle(command("createPeer", "g", ["room": "club@conference.example.org"]))
        await waitUntil { !errors("createPeer").isEmpty }
        XCTAssertEqual(errors("createPeer").first?["fatal"], .number(1), "this client has no group call peer")
    }

    func testTheCameraIsRefusedWhereThereIsNoneAndItsSwitchesFollow() async throws {
        let registry = VideoRendererRegistry()
        let view = RTCVideoView(frame: .zero)
        registry.install(view, kind: .local)
        registry.install(view, kind: .remote)
        let wrapper = WebRTCWrapper(registry: registry)
        let log = HostLog()
        let reader = Task {
            for await event in await wrapper.events { log.add("v", event) }
        }
        defer { reader.cancel() }

        await wrapper.handle(command("createPeer", "v"))
        for direction in ["sendonly", "recvonly", "inactive"] {
            await wrapper.handle(command("addTrack", "v", ["track": .string("v-" + direction), "kind": "video", "direction": .string(direction)]))
        }
        await wrapper.handle(command("attachVideoSender", "v", ["track": "v-sendonly"]))
        await waitUntil { log.host("v", "error").contains { $0["op"] == "attachVideoSender" } }
        await wrapper.handle(command("attachVideoSender", "v", ["track": "v-sendonly"]))
        await wrapper.switchCamera()
        await wrapper.handle(command("setVideoEnabled", "v", ["on": false]))
        await waitUntil { log.count("v") { if case .localVideo(_, false) = $0 { return true } else { return false } } >= 1 }
        await wrapper.handle(command("setVideoEnabled", "v", ["on": true]))
        await wrapper.handle(command("setLocalDescription", "v"))
        await waitUntil { log.host("v", "localDescription").first?["sdpType"] == "offer" }

        await wrapper.handle(command("closePeer", "v"))
        await waitUntil { log.count("v") { if case .localVideo(_, false) = $0 { return true } else { return false } } >= 2 }
        registry.setTrack(nil, kind: .remote)
        registry.remove(view, kind: .local)
        registry.remove(view, kind: .remote)
    }

    func testTheAudioRouteAndSessionCallsAnswerWithoutACall() async {
        let wrapper = WebRTCWrapper(registry: VideoRendererRegistry())
        await wrapper.configureAudioSession(enabled: true)
        await wrapper.configureAudioSession(enabled: false)
        await wrapper.setAudioActiveWithoutCallKit(true)
        _ = await wrapper.setSpeaker(true)
        _ = await wrapper.setSpeaker(false)
        await wrapper.setAudioActiveWithoutCallKit(false)
    }

    func testTheWiresNamesOfTheConnectionsStates() {
        let states: [(RTCPeerConnectionState, String)] = [
            (.new, "new"), (.connecting, "connecting"), (.connected, "connected"),
            (.disconnected, "disconnected"), (.failed, "failed"), (.closed, "closed")
        ]
        for (state, name) in states {
            XCTAssertEqual(WebRTCWrapper.connectionStateName(state), name)
        }
        XCTAssertEqual(WebRTCWrapper.gatheringStateName(.new), "new")
        XCTAssertEqual(WebRTCWrapper.gatheringStateName(.gathering), "gathering")
        XCTAssertEqual(WebRTCWrapper.gatheringStateName(.complete), "complete")
    }
}
