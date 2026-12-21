@preconcurrency import WebRTC
import XCTest
@testable import AnotherIM

/// The app's peer connection in a call that is up, driven as the engine drives it (media_host.tcl) against a second
/// connection in the test standing for the peer: the peer's video added is taken to receive only, our camera comes on
/// a line of its own, our offer crossed by the peer's is rolled back and leaves nothing behind, and a peer's offer that
/// will not apply is refused with no answer after it.
final class WebRTCRenegotiationTests: XCTestCase {
    private let pc = "pc-1"

    func testThePeersVideoIsTakenToReceiveOnlyAndOurCameraComesOnALineOfItsOwn() async throws {
        let rig = try await upCall()
        let theirs = try await rig.peerAddsVideo()
        XCTAssertEqual(Self.videoLines(theirs).map(\.direction), ["recvonly"])
        XCTAssertEqual(Self.videoLines(theirs).map(\.rejected), [false])

        let wantsSlot = await rig.wrapper.useCameraSlot(pc: pc)
        XCTAssertFalse(wantsSlot, "a line only received takes no camera")
        let added = await rig.wrapper.addVideo(pc: pc)
        XCTAssertEqual(added, .sent)
        let ours = try await rig.events.next(localDescription: "offer")
        XCTAssertEqual(Self.videoLines(ours).map(\.direction), ["recvonly", "sendrecv"])
        try await rig.answer(ours)
        let slot = await rig.wrapper.useCameraSlot(pc: pc)
        XCTAssertTrue(slot, "our own line, taken, sends")
    }

    func testOurOfferCrossedByThePeersIsRolledBackAndLeavesNoLineBehind() async throws {
        let rig = try await upCall()
        let added = await rig.wrapper.addVideo(pc: pc)
        XCTAssertEqual(added, .sent)
        _ = try await rig.events.next(localDescription: "offer")
        let theirs = try await rig.peerAddsVideo()
        XCTAssertEqual(Self.videoLines(theirs).map(\.direction), ["recvonly"])

        let again = await rig.wrapper.addVideo(pc: pc)
        XCTAssertEqual(again, .sent)
        let ours = try await rig.events.next(localDescription: "offer")
        XCTAssertEqual(Self.videoLines(ours).map(\.direction), ["recvonly", "sendrecv"])
    }

    func testAPeersOfferThatWillNotApplyIsRefusedAndNotAnswered() async throws {
        let rig = try await upCall()
        await rig.wrapper.handle(command("setRemoteDescription", ["sdpType": "offer", "sdp": "v=0\r\nnot an offer\r\n"]))
        let error = try await rig.events.next(type: "error")
        XCTAssertEqual(error["op"], "setRemoteDescription")
        XCTAssertEqual(error["sdpType"], "offer")
        XCTAssertEqual(error["fatal"], 1, "the engine rejects the peer's content and the call goes on")
        await rig.wrapper.handle(command("setLocalDescription", ["sdpType": "answer", "sdp": ""]))
        try await Task.sleep(for: .milliseconds(200))
        let after = await rig.events.all.filter { $0.type == "localDescription" || $0.type == "error" }
        XCTAssertEqual(after.count, 2, "the call's first offer and the refusal, nothing more")
    }
}

// MARK: - Helpers
extension WebRTCRenegotiationTests {
    struct Line {
        let direction: String
        let rejected: Bool
    }

    /// the video m-sections of a description in order: their direction and whether port 0 rejects them
    static func videoLines(_ sdp: String) -> [Line] {
        var lines: [Line] = []
        var rejected = false
        var direction = ""
        var inVideo = false
        func close() {
            if inVideo { lines.append(Line(direction: direction, rejected: rejected)) }
        }
        for row in sdp.split(whereSeparator: \.isNewline) {
            if row.hasPrefix("m=") {
                close()
                inVideo = row.hasPrefix("m=video")
                rejected = row.split(separator: " ").dropFirst().first == "0"
                direction = ""
            } else if ["a=sendrecv", "a=sendonly", "a=recvonly", "a=inactive"].contains(String(row)) {
                direction = String(row.dropFirst(2))
            }
        }
        close()
        return lines
    }

    func command(_ op: String, _ args: JSONValue = [:]) -> MediaHostCommand {
        MediaHostCommand(op: op, pc: pc, args: args)
    }

    /// what the app's connection told the engine, in order
    actor Events {
        struct Entry {
            let type: String
            let fields: TackyArgs
        }

        private(set) var all: [Entry] = []
        private var taken = 0

        func add(_ entry: Entry) {
            all.append(entry)
        }

        /// the next event of that type after the ones taken before
        func next(type: String, sdpType: String? = nil) async throws -> TackyArgs {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                if let index = all.indices.dropFirst(taken).first(where: { all[$0].type == type && (sdpType == nil || all[$0].fields["sdpType"]?.stringValue == sdpType) }) {
                    taken = index + 1
                    return all[index].fields
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            throw WebRTCFailure("no \(type) \(sdpType ?? "")")
        }

        func next(localDescription sdpType: String) async throws -> String {
            try await next(type: "localDescription", sdpType: sdpType)["sdp"]?.stringValue ?? ""
        }
    }

    /// the app's connection and the peer's, a voice call between them set up
    struct Rig {
        let wrapper: WebRTCWrapper
        let events: Events
        let peer: RTCPeerConnection
        let factory: RTCPeerConnectionFactory
        let pc: String

        /// the peer adds its camera and offers it; the app's answer, which the peer takes
        func peerAddsVideo() async throws -> String {
            let track = factory.videoTrack(with: factory.videoSource(), trackId: "peer-video")
            let lineInit = RTCRtpTransceiverInit()
            lineInit.direction = .sendRecv
            _ = peer.addTransceiver(with: track, init: lineInit)
            let offer = try await peer.offerAsync()
            try await peer.setLocalAsync(offer)
            await wrapper.handle(MediaHostCommand(op: "setRemoteDescription", pc: pc, args: ["sdpType": "offer", "sdp": .string(offer.sdp)]))
            await wrapper.handle(MediaHostCommand(op: "setLocalDescription", pc: pc, args: ["sdpType": "answer", "sdp": ""]))
            let answer = try await events.next(localDescription: "answer")
            try await peer.setRemoteAsync(RTCSessionDescription(type: .answer, sdp: answer))
            return answer
        }

        /// the peer answers the app's offer as it is, and the app takes the answer
        func answer(_ sdp: String) async throws {
            try await peer.setRemoteAsync(RTCSessionDescription(type: .offer, sdp: sdp))
            let answer = try await peer.answerAsync()
            try await peer.setLocalAsync(answer)
            await wrapper.handle(MediaHostCommand(op: "setRemoteDescription", pc: pc, args: ["sdpType": "answer", "sdp": .string(answer.sdp)]))
        }
    }

    func upCall() async throws -> Rig {
        let registry = await VideoRendererRegistry()
        let wrapper = WebRTCWrapper(registry: registry)
        let events = Events()
        let listening = Task {
            for await event in await wrapper.events {
                if case .host(_, let type, let fields) = event {
                    await events.add(.init(type: type, fields: fields))
                }
            }
        }
        let factory = RTCPeerConnectionFactory()
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.iceTransportPolicy = .relay
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let peer = try XCTUnwrap(factory.peerConnection(with: configuration, constraints: constraints, delegate: nil))
        addTeardownBlock {
            listening.cancel()
            await wrapper.closeAll()
            peer.close()
        }
        await wrapper.handle(command("createPeer", ["relayOnly": true]))
        await wrapper.handle(command("addTrack", ["track": "a1", "kind": "audio"]))
        await wrapper.handle(command("attachAudio", ["track": "a1"]))
        await wrapper.handle(command("setLocalDescription", ["sdpType": "offer"]))
        let rig = Rig(wrapper: wrapper, events: events, peer: peer, factory: factory, pc: pc)
        try await rig.answer(events.next(localDescription: "offer"))
        return rig
    }
}

private extension RTCPeerConnection {
    func offerAsync() async throws -> RTCSessionDescription {
        try await withCheckedThrowingContinuation { done in
            offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { description, error in
                if let description { done.resume(returning: description) } else { done.resume(throwing: error ?? WebRTCFailure("no offer")) }
            }
        }
    }

    func answerAsync() async throws -> RTCSessionDescription {
        try await withCheckedThrowingContinuation { done in
            answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { description, error in
                if let description { done.resume(returning: description) } else { done.resume(throwing: error ?? WebRTCFailure("no answer")) }
            }
        }
    }

    func setLocalAsync(_ description: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            setLocalDescription(description) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    func setRemoteAsync(_ description: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            setRemoteDescription(description) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }
}
