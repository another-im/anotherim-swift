import CallKit
import Foundation
import XCTest
@testable import AnotherIM

/// The Mac's stand-in for CallKit: a request comes back as the action
/// CXProvider would perform, an incoming call rings until it is answered,
/// declined or ended, and the audio session is taken when an answer or a
/// start is fulfilled and given back when the call ends.
final class InAppCallControllerTests: XCTestCase {
    private final class FakeRinger: InAppCallController.Ringer, @unchecked Sendable {
        var starts = 0
        var stops = 0
        func start() { starts += 1 }
        func stop() { stops += 1 }
    }

    private final class FakeAudio: InAppCallController.AudioSession, @unchecked Sendable {
        var active = false
        func activate() { active = true }
        func deactivate() { active = false }
    }

    private func next(_ iterator: inout AsyncStream<InAppCallController.Event>.Iterator) async -> InAppCallController.Event? {
        await iterator.next()
    }

    func testAnIncomingCallRingsUntilAnsweredAndTheAnswerTakesTheAudio() async throws {
        let ringer = FakeRinger()
        let audio = FakeAudio()
        let controller = InAppCallController(ringer: ringer, audio: audio)
        var events = controller.events.makeAsyncIterator()
        let call = UUID()

        try await controller.reportIncoming(callID: call, name: "Bob", video: false)
        XCTAssertEqual(ringer.starts, 1)
        XCTAssertEqual(controller.ringing, call)

        controller.requestAnswer(callID: call)
        XCTAssertEqual(ringer.stops, 1)
        XCTAssertNil(controller.ringing)
        guard case .action(.answer, let callID, let actionID) = await next(&events) else { return XCTFail("no answer action") }
        XCTAssertEqual(callID, call)
        XCTAssertFalse(audio.active, "not before the answer is done")

        controller.complete(actionID, success: true)
        XCTAssertTrue(audio.active)
        guard case .audioSession(true) = await next(&events) else { return XCTFail("the audio session was not activated") }
        XCTAssertEqual(controller.audioActiveFor, call)

        controller.reportEnded(callID: call, reason: .remoteEnded)
        guard case .audioSession(false) = await next(&events) else { return XCTFail("the audio session was not released") }
        XCTAssertFalse(audio.active)
    }

    func testADeclineStopsTheRingAndTakesNoAudio() async throws {
        let ringer = FakeRinger()
        let audio = FakeAudio()
        let controller = InAppCallController(ringer: ringer, audio: audio)
        var events = controller.events.makeAsyncIterator()
        let call = UUID()

        try await controller.reportIncoming(callID: call, name: "Bob", video: true)
        controller.requestEnd(callID: call)
        XCTAssertEqual(ringer.stops, 1)
        guard case .action(.end, _, let actionID) = await next(&events) else { return XCTFail("no end action") }
        controller.complete(actionID, success: true)
        XCTAssertFalse(audio.active)
    }

    func testAStartedCallTakesTheAudioOnceAndMuteComesBack() async {
        let audio = FakeAudio()
        let controller = InAppCallController(ringer: FakeRinger(), audio: audio)
        var events = controller.events.makeAsyncIterator()
        let call = ActiveCall(id: "sid", account: try! BareJID("ann@example.org"), peer: try! BareJID("bob@example.org"), name: "Bob", direction: .outgoing, video: false, state: .ringing) // swiftlint:disable:this force_try

        controller.requestStart(call)
        guard case .action(.start, _, let actionID) = await next(&events) else { return XCTFail("no start action") }
        controller.complete(actionID, success: true)
        controller.complete(actionID, success: true)
        guard case .audioSession(true) = await next(&events) else { return XCTFail("no audio session") }

        controller.requestMute(call, muted: true)
        guard case .mute(let callID, _, true) = await next(&events) else { return XCTFail("no mute") }
        XCTAssertEqual(callID, call.callKitID)
    }

    func testAFailedAnswerTakesNoAudio() async throws {
        let audio = FakeAudio()
        let controller = InAppCallController(ringer: FakeRinger(), audio: audio)
        var events = controller.events.makeAsyncIterator()
        let call = UUID()
        try await controller.reportIncoming(callID: call, name: "Bob", video: false)
        controller.requestAnswer(callID: call)
        guard case .action(.answer, _, let actionID) = await next(&events) else { return XCTFail("no answer action") }
        controller.complete(actionID, success: false)
        XCTAssertFalse(audio.active)
        XCTAssertNil(controller.audioActiveFor)
    }
}
