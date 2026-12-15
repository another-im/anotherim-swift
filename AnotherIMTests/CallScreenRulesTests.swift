import AVFoundation
import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The call screen's rules that need no media: which screen shows while a call rings, the screen kept awake, our
/// camera held off while the app is away, the peer's own state, the call minimised and the self-view's mirror.
@MainActor
final class CallScreenRulesTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    private func call(_ direction: CallDirection = .outgoing, video: Bool = false, state: CallState = .connected) -> ActiveCall {
        ActiveCall(id: "tk-1", account: account, peer: contact, name: "Ann", direction: direction, video: video, state: state)
    }

    // MARK: - While it rings

    func testAnIncomingCallRingsInTheSystemsBannerAloneOnAPhone() {
        var ringing = call(.incoming, state: .incoming)
        XCTAssertFalse(CallPresentation.showsScreen(ringing, minimised: false, systemRingsAlone: true))
        ringing.isKnownToCallKit = true
        XCTAssertFalse(CallPresentation.showsScreen(ringing, minimised: false, systemRingsAlone: true))
        var answered = ringing
        answered.state = .connecting
        XCTAssertTrue(CallPresentation.showsScreen(answered, minimised: false, systemRingsAlone: true))
    }

    func testTheMacKeepsItsRingingScreenOnceCallKitHasTheCall() {
        var ringing = call(.incoming, state: .incoming)
        XCTAssertFalse(CallPresentation.showsScreen(ringing, minimised: false, systemRingsAlone: false))
        ringing.isKnownToCallKit = true
        XCTAssertTrue(CallPresentation.showsScreen(ringing, minimised: false, systemRingsAlone: false))
    }

    func testAMinimisedCallHasNoScreen() {
        XCTAssertTrue(CallPresentation.showsScreen(call(state: .calling), minimised: false, systemRingsAlone: true))
        XCTAssertFalse(CallPresentation.showsScreen(call(), minimised: true, systemRingsAlone: true))
    }

    // MARK: - The screen kept awake

    func testTheScreenStaysAwakeWhileALiveCallsScreenShows() {
        XCTAssertFalse(CallPresentation.keepsScreenAwake(nil, minimised: false))
        XCTAssertTrue(CallPresentation.keepsScreenAwake(call(), minimised: false, systemRingsAlone: true))
        XCTAssertTrue(CallPresentation.keepsScreenAwake(call(state: .calling), minimised: false, systemRingsAlone: true))
        XCTAssertFalse(CallPresentation.keepsScreenAwake(call(state: .ended), minimised: false, systemRingsAlone: true))
        XCTAssertFalse(CallPresentation.keepsScreenAwake(call(.incoming, state: .incoming), minimised: false, systemRingsAlone: true), "the system's banner rings, not our screen")
    }

    func testAMinimisedCallKeepsTheScreenAwakeOnlyWhileItSendsOurCamera() {
        XCTAssertFalse(CallPresentation.keepsScreenAwake(call(), minimised: true))
        var video = call(video: true)
        XCTAssertTrue(CallPresentation.keepsScreenAwake(video, minimised: true))
        video.isVideoEnabled = false
        XCTAssertFalse(CallPresentation.keepsScreenAwake(video, minimised: true))
    }

    func testTheModelLetsTheScreenSleepWhenTheCallIsOver() async throws {
        let (model, _) = try await makeModel()
        let awake = Flags()
        model.setScreenAwake = { awake.values.append($0) }
        await model.startCall(to: contact, account: account, video: false)
        XCTAssertEqual(awake.values, [true])
        model.minimise()
        XCTAssertEqual(awake.values, [true, false])
        model.restore()
        XCTAssertEqual(awake.values, [true, false, true])
        model.hangUp()
        await waitUntil { await MainActor.run { model.activeCall?.isLive != true } }
        XCTAssertEqual(awake.values.last, false)
    }

    // MARK: - Our camera while the app is away

    func testOurCameraIsHeldOffWhileTheAppIsAwayOnAPhone() {
        XCTAssertTrue(CallPresentation.sendsVideo(userOn: true, inFront: true, pausesAway: true))
        XCTAssertFalse(CallPresentation.sendsVideo(userOn: true, inFront: false, pausesAway: true))
        XCTAssertFalse(CallPresentation.sendsVideo(userOn: false, inFront: true, pausesAway: true))
        XCTAssertTrue(CallPresentation.sendsVideo(userOn: true, inFront: false, pausesAway: false), "a Mac's camera goes on with its window away")
    }

    func testTheEngineHearsTheCameraOffAwayAndOnAgainBackWithoutTheUsersChoiceChanging() async throws {
        let (model, transport) = try await makeModel()
        model.setForeground(true)
        await model.startCall(to: contact, account: account, video: true)
        await settle()
        XCTAssertNil(transport.last("calls", "set_video"), "a video call starts with the camera on")
        model.setForeground(false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        XCTAssertEqual(model.activeCall?.isVideoEnabled, true)
        model.setForeground(true)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 1 }
        XCTAssertEqual(transport.calls("calls", "set_video").count, 2)
    }

    func testACameraTheUserTurnedOffStaysOffBackInFront() async throws {
        let (model, transport) = try await makeModel()
        model.setForeground(true)
        await model.startCall(to: contact, account: account, video: true)
        model.toggleVideo()
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        model.setForeground(false)
        model.setForeground(true)
        await settle()
        XCTAssertEqual(transport.calls("calls", "set_video").count, 1)
    }

    // MARK: - The peer's state

    func testThePeersStateIsKeptOnTheCall() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account, video: true)
        let args: TackyArgs = ["acc": .string(account.rawValue), "sid": "tk-out", "held": 0, "audio_muted": 1, "video_muted": 1]
        transport.emit("calls", "PeerState", args)
        await waitUntil { await MainActor.run { model.activeCall?.peerVideoMuted == true } }
        XCTAssertEqual(model.activeCall?.peerAudioMuted, true)
        XCTAssertEqual(model.activeCall?.peerHeld, false)
        XCTAssertEqual(model.activeCall?.isPeerVideoPaused, true)
        transport.emit("calls", "PeerState", ["acc": .string(account.rawValue), "sid": "tk-out", "held": 0, "audio_muted": 0, "video_muted": 0])
        await waitUntil { await MainActor.run { model.activeCall?.isPeerVideoPaused == false } }
        XCTAssertNil(model.activeCall?.peerNote)
    }

    func testAPeerOnHoldIsPaused() {
        var held = call(video: true)
        held.takePeerState(TackyTypes.CallsPeerStateEvent(fromWire: .object(["held": 1, "audio_muted": 0, "video_muted": 0])))
        XCTAssertTrue(held.isPeerVideoPaused)
        XCTAssertNotNil(held.peerNote)
    }

    // MARK: - Minimised

    func testACallEndingMinimisedLeavesNoScreen() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account, video: false)
        model.minimise()
        XCTAssertTrue(model.isMinimised)
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "declined"])
        await waitUntil { await MainActor.run { model.activeCall == nil } }
        XCTAssertFalse(model.isMinimised)
    }

    func testARingingCallIsNeverMinimised() async throws {
        let (model, transport) = try await makeModel()
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-in", "from": .string(contact.rawValue), "video": false])
        await waitUntil { await MainActor.run { model.activeCall?.id == "tk-in" } }
        model.minimise()
        XCTAssertFalse(model.isMinimised)
    }

    // MARK: - The self-view's mirror

    func testTheSelfViewIsAMirrorUnlessTheCameraIsTheBackOne() {
        XCTAssertTrue(WebRTCCameraState.mirrors(.front))
        XCTAssertTrue(WebRTCCameraState.mirrors(.unspecified))
        XCTAssertFalse(WebRTCCameraState.mirrors(.back))
        var camera = WebRTCCameraState()
        camera.toggle()
        XCTAssertEqual(camera.position, .back)
        camera.reset()
        XCTAssertEqual(camera.position, .front)
    }

    // MARK: - Helpers

    private final class Flags {
        var values: [Bool] = []
    }

    private func makeModel() async throws -> (CallsModel, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.module == "calls", frame.method == "start" {
                transport.answer(token, "tk-out")
            } else {
                transport.answer(token, "")
            }
        }
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: FakeCallKit(), callersURL: url)
        model.checkPermissions = { _ in CallPermissionResult(microphone: true, camera: true) }
        model.setScreenAwake = { _ in }
        await model.start()
        addTeardownBlock { await model.stop() }
        return (model, transport)
    }
}
