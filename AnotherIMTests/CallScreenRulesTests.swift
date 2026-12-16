import AVFoundation
import Combine
import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The call screen's rules that need no media: which screen shows while a call rings, the screen kept awake, our
/// camera held off while the app is away, the peer's own state, the self-view's mirror, the small video's corner
/// after a throw, the pinch's zoom, what the call's window draws and takes touches on and the proximity sensor.
@MainActor
final class CallScreenRulesTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let callKit = FakeCallKit()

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

    func testTheSmallVideosCornerOutlivesTheScreenAndGoesWithTheCall() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account, video: true)
        model.selfViewCorner = .bottomLeading
        model.minimise()
        model.restore()
        XCTAssertEqual(model.selfViewCorner, .bottomLeading)
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "ended"])
        await waitUntil { await MainActor.run { model.activeCall?.isLive == false } }
        XCTAssertEqual(model.selfViewCorner, .bottomLeading, "kept while the ended call stays")
        model.closeFinished()
        XCTAssertEqual(model.selfViewCorner, .topTrailing)
    }

    func testTheVideoMadeLargeOutlivesTheScreenAndGoesWithTheCall() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account, video: true)
        model.isSelfViewSwapped = true
        model.minimise()
        model.restore()
        XCTAssertTrue(model.isSelfViewSwapped)
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "ended"])
        await waitUntil { await MainActor.run { model.activeCall?.isLive == false } }
        XCTAssertTrue(model.isSelfViewSwapped, "kept while the ended call stays")
        model.closeFinished()
        XCTAssertFalse(model.isSelfViewSwapped)
    }

    func testARingingCallIsNeverMinimised() async throws {
        let (model, transport) = try await makeModel()
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-in", "from": .string(contact.rawValue), "video": false])
        await waitUntil { await MainActor.run { model.activeCall?.id == "tk-in" } }
        model.minimise()
        XCTAssertFalse(model.isMinimised)
    }

    // MARK: - The call's window

    func testTheCallsWindowDrawsTheScreenTheBarOrNothing() {
        XCTAssertEqual(CallPresentation.layer(nil, minimised: false), .none)
        XCTAssertEqual(CallPresentation.layer(call(state: .calling), minimised: false, systemRingsAlone: true), .screen)
        XCTAssertEqual(CallPresentation.layer(call(), minimised: true, systemRingsAlone: true), .bar)
        XCTAssertEqual(CallPresentation.layer(call(state: .ended), minimised: false, systemRingsAlone: true), .screen, "Retry and Close")
        XCTAssertEqual(CallPresentation.layer(call(state: .ended), minimised: true, systemRingsAlone: true), .none)
    }

    func testARingingCallLeavesTheWindowEmptyWhereTheSystemRingsAlone() {
        var ringing = call(.incoming, state: .incoming)
        ringing.isKnownToCallKit = true
        XCTAssertEqual(CallPresentation.layer(ringing, minimised: false, systemRingsAlone: true), .none)
        XCTAssertEqual(CallPresentation.layer(ringing, minimised: false, systemRingsAlone: false), .screen)
    }

    func testTheWindowTakesATouchOnlyOnWhatItDraws() {
        let bar = CGRect(x: 0, y: 47, width: 390, height: 44)
        let tile = CGRect(x: 250, y: 600, width: 120, height: 160)
        XCTAssertTrue(CallPresentation.takesTouch(at: CGPoint(x: 10, y: 60), layer: .bar, drawn: [bar, tile]))
        XCTAssertTrue(CallPresentation.takesTouch(at: CGPoint(x: 300, y: 700), layer: .bar, drawn: [bar, tile]))
        XCTAssertFalse(CallPresentation.takesTouch(at: CGPoint(x: 10, y: 700), layer: .bar, drawn: [bar, tile]), "between the views, to the app")
        XCTAssertFalse(CallPresentation.takesTouch(at: CGPoint(x: 10, y: 20), layer: .bar, drawn: [bar]), "the status bar's strip")
        XCTAssertTrue(CallPresentation.takesTouch(at: CGPoint(x: 10, y: 700), layer: .screen, drawn: []))
        XCTAssertFalse(CallPresentation.takesTouch(at: CGPoint(x: 10, y: 60), layer: .none, drawn: [bar]))
    }

    func testTheBarsRoomIsItsHeightAndGoesWithIt() {
        let room = CallWindowRoom()
        room.place(.bar, CGRect(x: 0, y: 47, width: 390, height: 44))
        XCTAssertEqual(room.barHeight, 44)
        room.place(.bar, nil)
        XCTAssertEqual(room.barHeight, 0)
        XCTAssertTrue(room.drawn.isEmpty)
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

    // MARK: - The small video's corner

    private let layout = CallTileLayout(
        area: CGSize(width: 390, height: 844),
        insets: EdgeInsets(top: 160, leading: 16, bottom: 300, trailing: 16),
        tile: CGSize(width: 112, height: 164)
    )

    func testTheCornersKeepClearOfTheBars() {
        XCTAssertEqual(layout.origin(.topLeading), CGPoint(x: 16, y: 160))
        XCTAssertEqual(layout.origin(.topTrailing), CGPoint(x: 262, y: 160))
        XCTAssertEqual(layout.origin(.bottomTrailing), CGPoint(x: 262, y: 380))
        let cramped = CallTileLayout(area: CGSize(width: 390, height: 500), insets: layout.insets, tile: layout.tile)
        XCTAssertEqual(cramped.origin(.bottomLeading).y, 160, "never above the top corners")
    }

    func testALetGoTileGoesToTheNearestCorner() {
        XCTAssertEqual(layout.corner(releasedAt: CGPoint(x: 40, y: 170), velocity: .zero), .topLeading)
        XCTAssertEqual(layout.corner(releasedAt: CGPoint(x: 240, y: 360), velocity: .zero), .bottomTrailing)
    }

    func testAThrowCarriesTheTilePastTheMiddle() {
        let topTrailing = layout.origin(.topTrailing)
        XCTAssertEqual(layout.corner(releasedAt: topTrailing, velocity: .zero), .topTrailing)
        XCTAssertEqual(layout.corner(releasedAt: topTrailing, velocity: CGSize(width: -3000, height: 0)), .topLeading)
        XCTAssertEqual(layout.corner(releasedAt: topTrailing, velocity: CGSize(width: 0, height: 3000)), .bottomTrailing)
        XCTAssertEqual(CallTileLayout.projected(100, velocity: 1000), 100 - 1000 / (1000 * log(0.99)), accuracy: 0.001)
    }

    // MARK: - The security row

    func testTheSecurityRowComesWithTheEmojiOrTheSeal() {
        var sealed = call()
        XCTAssertFalse(sealed.showsSecurity)
        sealed.encryption = "omemo"
        XCTAssertTrue(sealed.showsSecurity)
        var compared = call()
        compared.sas = [CallSASEmoji(emoji: "🐶", name: "Dog")]
        XCTAssertTrue(compared.showsSecurity)
        compared.state = .ended
        XCTAssertFalse(compared.showsSecurity, "gone once the call is over")
    }

    func testAnEmojiWithNoNameIsReadAsItself() {
        var gateway = call()
        gateway.sas = [CallSASEmoji(emoji: "🐶", name: "Dog"), CallSASEmoji(emoji: "🔑", name: "")]
        XCTAssertTrue(gateway.securityWords.hasSuffix("Dog, 🔑"))
    }

    // MARK: - The pinch's zoom

    private let screen = CGSize(width: 390, height: 844)

    func testTheZoomStaysBetweenOneAndItsMaximum() {
        XCTAssertEqual(CallZoom(gestureScale: 0.5, pinchLocation: CGPoint(x: 195, y: 422), translation: .zero, size: screen).scale, 1)
        XCTAssertEqual(CallZoom(gestureScale: 40, pinchLocation: CGPoint(x: 195, y: 422), translation: .zero, size: screen).scale, CallZoom.maxScale)
        XCTAssertEqual(CallZoom(gestureScale: 0.5, pinchLocation: CGPoint(x: 10, y: 10), translation: CGSize(width: 50, height: 50), size: screen).offset, .zero)
    }

    func testThePointUnderTheFingersStaysPut() {
        let location = CGPoint(x: 300, y: 200)
        let zoom = CallZoom(gestureScale: 3, pinchLocation: location, translation: .zero, size: screen)
        let fromCentre = CGSize(width: location.x - screen.width / 2, height: location.y - screen.height / 2)
        XCTAssertEqual(fromCentre.width * zoom.scale + zoom.offset.width, fromCentre.width, accuracy: 0.001)
        XCTAssertEqual(fromCentre.height * zoom.scale + zoom.offset.height, fromCentre.height, accuracy: 0.001)
    }

    func testThePanNeverUncoversTheEdge() {
        let zoom = CallZoom(gestureScale: 2, pinchLocation: CGPoint(x: 195, y: 422), translation: CGSize(width: 2000, height: -2000), size: screen)
        XCTAssertEqual(zoom.offset.width, screen.width / 2)
        XCTAssertEqual(zoom.offset.height, -screen.height / 2)
    }

    func testAFingerLiftedDoesNotMoveThePicture() {
        var pinch = CallPinch(location: CGPoint(x: 100, y: 100), touches: 2)
        pinch.update(location: CGPoint(x: 120, y: 110), touches: 2)
        XCTAssertEqual(pinch.translation, CGSize(width: 20, height: 10))
        pinch.update(location: CGPoint(x: 200, y: 300), touches: 1)
        XCTAssertEqual(pinch.translation, CGSize(width: 20, height: 10))
        pinch.update(location: CGPoint(x: 205, y: 300), touches: 1)
        XCTAssertEqual(pinch.translation, CGSize(width: 25, height: 10))
    }

    // MARK: - Helpers

    @MainActor private final class Flags {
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
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit, callersURL: url)
        model.checkPermissions = { _ in CallPermissionResult(microphone: true, camera: true) }
        model.setScreenAwake = { _ in }
        model.setProximityMonitored = { _ in }
        await model.start()
        addTeardownBlock { await model.stop() }
        return (model, transport)
    }
}

// MARK: - Our camera swapped large

extension CallScreenRulesTests {
    func testOurCameraIsLargeOnlyWhileItIsOn() {
        var ours = call(video: true)
        ours.isRemoteVideoAvailable = true
        ours.isLocalVideoAvailable = true
        ours.isVideoEnabled = true
        XCTAssertTrue(CallPresentation.showsSelfViewLarge(ours, swapped: true))
        XCTAssertFalse(CallPresentation.showsSelfViewLarge(ours, swapped: false))
        ours.isVideoEnabled = false
        XCTAssertFalse(CallPresentation.showsSelfViewLarge(ours, swapped: true), "turned off: the peer's video is large again")
        ours.isVideoEnabled = true
        ours.isLocalVideoAvailable = false
        XCTAssertFalse(CallPresentation.showsSelfViewLarge(ours, swapped: true), "no camera")
    }
}

// MARK: - The small video let go

extension CallScreenRulesTests {
    func testALetGoTileSpringsOnFromTheFingersSpeed() {
        XCTAssertEqual(CallTileLayout.springVelocity(CGSize(width: 1000, height: 0), toward: CGSize(width: 200, height: 0)), 5)
        XCTAssertEqual(CallTileLayout.springVelocity(CGSize(width: 0, height: 1000), toward: CGSize(width: 200, height: 0)), 0, "across the way")
        XCTAssertEqual(CallTileLayout.springVelocity(CGSize(width: -400, height: 0), toward: CGSize(width: 200, height: 0)), -2, "thrown away from it")
        XCTAssertEqual(CallTileLayout.springVelocity(CGSize(width: 1000, height: 1000), toward: .zero), 0, "already there")
    }
}

// MARK: - The proximity sensor

extension CallScreenRulesTests {
    func testTheSensorWatchesOnlyALiveVoiceCallCallKitDoesNotHave() {
        let receiver: [AVAudioSession.Port] = [.builtInReceiver]
        XCTAssertFalse(CallPresentation.monitorsProximity(nil, outputs: receiver))
        var voice = call()
        XCTAssertTrue(CallPresentation.monitorsProximity(voice, outputs: receiver))
        XCTAssertTrue(CallPresentation.monitorsProximity(call(state: .calling), outputs: receiver))
        XCTAssertFalse(CallPresentation.monitorsProximity(call(video: true), outputs: receiver), "a video call is looked at")
        XCTAssertFalse(CallPresentation.monitorsProximity(call(.incoming, state: .incoming), outputs: receiver))
        XCTAssertFalse(CallPresentation.monitorsProximity(call(state: .ended), outputs: receiver))
        voice.isKnownToCallKit = true
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: receiver), "left to the system")
    }

    func testTheSensorWatchesOnlyWhileTheSoundComesFromTheEarpiece() {
        let voice = call()
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: [.builtInSpeaker]))
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: [.headphones]))
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: [.bluetoothHFP]))
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: [.bluetoothA2DP]))
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: [.carAudio]))
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: [.builtInReceiver, .airPlay]))
        XCTAssertFalse(CallPresentation.monitorsProximity(voice, outputs: []), "no route")
    }

    func testTheSensorFollowsTheRouteAndIsLetGoWhenTheCallIsOver() async throws {
        let (model, transport) = try await makeModel()
        let monitored = Flags()
        model.setProximityMonitored = { monitored.values.append($0) }
        model.audioOutputs = { [.builtInReceiver] }
        await model.startCall(to: contact, account: account, video: false)
        await waitUntil { await MainActor.run { model.activeCall?.isKnownToCallKit == true } }
        XCTAssertNotEqual(monitored.values.last, true, "CallKit has it")
        let callKitID = try XCTUnwrap(model.activeCall?.callKitID)
        callKit.deliver(.transactionFailed(.start, callKitID, "refused"))
        await waitUntil { await MainActor.run { model.activeCall?.isKnownToCallKit == false } }
        XCTAssertEqual(monitored.values.last, true)
        model.audioOutputs = { [.builtInSpeaker] }
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await waitUntil { await MainActor.run { monitored.values.last == false } }
        model.audioOutputs = { [.builtInReceiver] }
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await waitUntil { await MainActor.run { monitored.values.last == true } }
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "ended"])
        await waitUntil { await MainActor.run { model.activeCall?.isLive != true } }
        XCTAssertEqual(monitored.values.last, false)
    }
}

// MARK: - Our camera running while the app is away

extension CallScreenRulesTests {
    func testTheCameraRunsAwayOnlyInTheSystemsPictureInPictureLetMultitaskAndNotTaken() {
        var camera = CallPresentation.CameraAway(inFront: false)
        XCTAssertFalse(camera.runsAway)
        camera.systemPiPActive = true
        XCTAssertFalse(camera.runsAway, "not let multitask")
        camera.multitasking = true
        XCTAssertTrue(camera.runsAway)
        camera.interrupted = true
        XCTAssertFalse(camera.runsAway, "picture in picture put aside or the phone locked")
        camera.interrupted = false
        camera.systemPiPActive = false
        XCTAssertFalse(camera.runsAway)
    }

    func testOurCameraIsSentAwayWhileItRunsThereAndNeverAgainstTheUsersChoice() {
        XCTAssertTrue(CallPresentation.sendsVideo(userOn: true, inFront: false, pausesAway: true, cameraRunsAway: true))
        XCTAssertFalse(CallPresentation.sendsVideo(userOn: false, inFront: false, pausesAway: true, cameraRunsAway: true))
        XCTAssertFalse(CallPresentation.sendsVideo(userOn: true, inFront: false, pausesAway: true))
    }

    func testTheCameraLetMultitaskAloneStillGoesOffAway() async throws {
        let (model, transport) = try await makeModel()
        model.setForeground(true)
        await model.startCall(to: contact, account: account, video: true)
        model.cameraAccessChanged(multitasking: true, interrupted: false)
        model.setForeground(false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        XCTAssertEqual(transport.calls("calls", "set_video").count, 1)
    }
}

// MARK: - Our camera in the system's picture in picture

extension CallScreenRulesTests {
    func testOurCameraStaysOnInPictureInPictureUntilTheSystemTakesItAndAgainOnceItGivesItBack() async throws {
        let (model, transport) = try await makeModel()
        model.setForeground(true)
        await model.startCall(to: contact, account: account, video: true)
        model.cameraAccessChanged(multitasking: true, interrupted: false)
        model.setSystemPiPActive(true)
        model.setForeground(false)
        await settle()
        XCTAssertNil(transport.last("calls", "set_video"), "picture in picture lets the camera run")
        model.cameraAccessChanged(multitasking: true, interrupted: true)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        model.cameraAccessChanged(multitasking: true, interrupted: false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 1 }
        model.setSystemPiPActive(false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        XCTAssertFalse(model.isSystemPiPActive)
        model.setForeground(true)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 1 }
        XCTAssertEqual(transport.calls("calls", "set_video").count, 4)
    }

    func testPictureInPictureWithoutTheCameraLetMultitaskStillPausesIt() async throws {
        let (model, transport) = try await makeModel()
        model.setForeground(true)
        await model.startCall(to: contact, account: account, video: true)
        model.setSystemPiPActive(true)
        model.setForeground(false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        XCTAssertTrue(model.isSystemPiPActive)
    }
}

// MARK: - The small video's room

extension CallScreenRulesTests {
    func testTheTilesRoomComesFromTheBarsHeightsAndTheSafeArea() {
        let safe = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        let shown = CallScreen.tileInsets(safeArea: safe, topBar: 120, controls: 200)
        XCTAssertEqual(shown.top, 59 + 120 + 12)
        XCTAssertEqual(shown.bottom, 200 + 20 + 12)
        XCTAssertEqual(shown.leading, 16)
        let hidden = CallScreen.tileInsets(safeArea: safe, topBar: 0, controls: 0)
        XCTAssertEqual(hidden.top, 59 + 12)
        XCTAssertEqual(hidden.bottom, 34 + 12)
    }
}

// MARK: - The call published only when it changes

extension CallScreenRulesTests {
    func testAnEventThatChangesNothingDoesNotPublishTheCallAgain() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account, video: true)
        let state: TackyArgs = ["acc": .string(account.rawValue), "sid": "tk-out", "held": 0, "audio_muted": 0, "video_muted": 1]
        transport.emit("calls", "PeerState", state)
        await waitUntil { await MainActor.run { model.activeCall?.peerVideoMuted == true } }
        let published = Flags()
        let watch = model.$activeCall.dropFirst().sink { _ in MainActor.assumeIsolated { published.values.append(true) } }
        defer { watch.cancel() }
        transport.emit("calls", "PeerState", state)
        transport.emit("calls", "PeerState", ["acc": .string(account.rawValue), "sid": "tk-out", "held": 0, "audio_muted": 1, "video_muted": 1])
        await waitUntil { await MainActor.run { model.activeCall?.peerAudioMuted == true } }
        XCTAssertEqual(published.values.count, 1, "the same state again is not a change")
    }
}

// MARK: - The call's time

extension CallScreenRulesTests {
    func testTheTimeTicksOnTheCallsWholeSeconds() {
        var connected = call()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000.37)
        connected.connectedAt = start
        let tick = connected.lastWholeSecond(at: start.addingTimeInterval(65.8))
        XCTAssertEqual(tick.timeIntervalSince(start), 65, accuracy: 0.000_001)
        XCTAssertEqual(connected.lastWholeSecond(at: start.addingTimeInterval(-1)), start, "a clock behind starts at the call")
        for second in 0 ..< 3600 {
            let status = connected.status(at: start.addingTimeInterval(Double(second)))
            XCTAssertEqual(status, String(format: "%02d:%02d", second / 60, second % 60))
        }
        XCTAssertEqual(call().lastWholeSecond(at: start), start, "no start yet: from now")
    }
}

// MARK: - The name and picture over the buttons

extension CallScreenRulesTests {
    func testTheNameAndPictureRiseOverTheButtonsButNeverIntoTheFoldButtonsRow() {
        XCTAssertEqual(CallScreen.identityLift(screen: 844, identity: 300, controls: 200, top: 59 + 44), 0, "room enough")
        XCTAssertEqual(CallScreen.identityLift(screen: 667, identity: 300, controls: 200, top: 20 + 44), 52.5)
        XCTAssertEqual(CallScreen.identityLift(screen: 667, identity: 520, controls: 260, top: 20 + 44), 9.5, "the top stays under the fold button's row")
        XCTAssertEqual(CallScreen.identityLift(screen: 667, identity: 560, controls: 260, top: 20 + 44), 0, "no room above: not lifted into the row")
    }
}
