import AVFoundation
import Foundation
import XCTest
@testable import AnotherIM

/// One call's state as a phase and each side's media, and the rules read from it: what the call's window draws and
/// takes touches on, the buttons, the screen kept awake, the proximity sensor, the system's picture in picture, the
/// video CallKit hears of, our camera held off while the app is away and the route a camera turned on takes.
final class CallRulesTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let ended = CallPhase.ended(CallEnd(outcome: .ended, reason: "", failed: false, at: Date(timeIntervalSince1970: 0)))
    private let folded = CallStage(fold: .bar)
    private let pip = CallStage(fold: .pip)

    private func call(_ phase: CallPhase = .live, direction: CallDirection = .outgoing) -> CallSnapshot {
        CallSnapshot(id: "tk-1", callKitID: UUID(), account: account, peer: contact, name: "Ann", direction: direction, phase: phase)
    }

    private func peerVideo(_ phase: CallPhase = .live) -> CallSnapshot {
        var video = call(phase)
        video.peerMedia.sendsVideo = true
        video.isPeerVideoRendering = true
        return video
    }

    private func cameraOn() -> CallSnapshot {
        var video = call()
        video.camera = .on
        return video
    }

    // MARK: - The snapshot

    func testACallIsLiveUntilItEnds() {
        for phase in [CallPhase.placing, .ringingOut, .ringingIn, .connecting, .live] {
            XCTAssertTrue(call(phase).isLive, "\(phase)")
        }
        XCTAssertFalse(call(ended).isLive)
    }

    func testOnlyAnIncomingCallRingsIn() {
        XCTAssertTrue(call(.ringingIn, direction: .incoming).isRingingIn)
        XCTAssertFalse(call(.ringingOut).isRingingIn)
        XCTAssertFalse(call(.live, direction: .incoming).isRingingIn)
    }

    func testTheCameraIsOnOnlyWhileItIsOnAndNotPausedAway() {
        var video = cameraOn()
        XCTAssertTrue(video.isCameraOn)
        video.isCameraPausedAway = true
        XCTAssertFalse(video.isCameraOn)
        for camera in [CallCamera.off, .pending, .refused(.permission)] {
            var other = call()
            other.camera = camera
            XCTAssertFalse(other.isCameraOn, "\(camera)")
        }
    }

    func testThePeersVideoShowsOnlyWhileLiveRenderingNotMutedAndNotHeld() {
        XCTAssertTrue(peerVideo().showsPeerVideo)
        XCTAssertFalse(peerVideo(.connecting).showsPeerVideo)
        XCTAssertFalse(call().showsPeerVideo, "nothing rendering")
        var muted = peerVideo()
        muted.peerMedia.videoMuted = true
        XCTAssertFalse(muted.showsPeerVideo)
        var held = peerVideo()
        held.peerMedia.held = true
        XCTAssertFalse(held.showsPeerVideo)
    }

    func testVideoIsInPlayWithEitherSidesVideo() {
        XCTAssertTrue(cameraOn().videoInPlay)
        XCTAssertTrue(peerVideo().videoInPlay)
        XCTAssertFalse(call().videoInPlay)
    }

    // MARK: - The call's window

    func testNoCallDrawsNothing() {
        XCTAssertEqual(CallRules.surface(nil, stage: CallStage()), .none)
    }

    func testAnIncomingCallRingsInTheSystemsBannerAloneOnAPhone() {
        var ringing = call(.ringingIn, direction: .incoming)
        ringing.isKnownToCallKit = true
        XCTAssertEqual(CallRules.surface(ringing, stage: CallStage(), systemRingsAlone: true), .none)
    }

    func testTheMacShowsItsRingingScreenOnceCallKitHasTheCall() {
        var ringing = call(.ringingIn, direction: .incoming)
        XCTAssertEqual(CallRules.surface(ringing, stage: CallStage(), systemRingsAlone: false), .none)
        ringing.isKnownToCallKit = true
        XCTAssertEqual(CallRules.surface(ringing, stage: CallStage(), systemRingsAlone: false), .screen)
    }

    func testARingingCallIsNeverABar() {
        var ringing = call(.ringingIn, direction: .incoming)
        ringing.isKnownToCallKit = true
        XCTAssertEqual(CallRules.surface(ringing, stage: folded, systemRingsAlone: false), .screen)
        XCTAssertEqual(CallRules.surface(ringing, stage: folded, systemRingsAlone: true), .none)
    }

    func testAnOpenCallShowsTheScreen() {
        for phase in [CallPhase.placing, .ringingOut, .connecting, .live] {
            XCTAssertEqual(CallRules.surface(call(phase), stage: CallStage(), systemRingsAlone: true), .screen, "\(phase)")
        }
    }

    func testAFoldedLiveCallIsABar() {
        for phase in [CallPhase.placing, .ringingOut, .connecting, .live] {
            XCTAssertEqual(CallRules.surface(call(phase), stage: folded, systemRingsAlone: true), .bar, "\(phase)")
            XCTAssertEqual(CallRules.surface(call(phase), stage: pip, systemRingsAlone: true), .bar, "\(phase)")
        }
    }

    func testAnEndedCallShowsTheScreenUntilClosed() {
        XCTAssertEqual(CallRules.surface(call(ended), stage: CallStage(), systemRingsAlone: true), .screen)
        XCTAssertEqual(CallRules.surface(call(ended), stage: folded, systemRingsAlone: true), .screen)
    }

    func testTheWindowTakesATouchOnlyOnWhatItDraws() {
        let bar = CGRect(x: 0, y: 44, width: 400, height: 36)
        let tile = CGRect(x: 280, y: 600, width: 100, height: 140)
        XCTAssertTrue(CallRules.takesTouch(at: CGPoint(x: 10, y: 60), surface: .bar, drawn: [bar, tile]))
        XCTAssertTrue(CallRules.takesTouch(at: CGPoint(x: 300, y: 700), surface: .bar, drawn: [bar, tile]))
        XCTAssertFalse(CallRules.takesTouch(at: CGPoint(x: 10, y: 700), surface: .bar, drawn: [bar, tile]), "between the views, to the app")
        XCTAssertTrue(CallRules.takesTouch(at: CGPoint(x: 10, y: 700), surface: .screen, drawn: []))
        XCTAssertFalse(CallRules.takesTouch(at: CGPoint(x: 10, y: 60), surface: .none, drawn: [bar]))
    }

    // MARK: - The screen's parts

    func testOurCameraIsLargeOnlyWhileChosenOnAndRendering() {
        var video = cameraOn()
        video.isSelfViewRendering = true
        let large = CallStage(isSelfViewLarge: true)
        XCTAssertTrue(CallRules.showsSelfViewLarge(video, stage: large))
        XCTAssertFalse(CallRules.showsSelfViewLarge(video, stage: CallStage()), "not chosen")
        var paused = video
        paused.isCameraPausedAway = true
        XCTAssertFalse(CallRules.showsSelfViewLarge(paused, stage: large))
        var notRendering = video
        notRendering.isSelfViewRendering = false
        XCTAssertFalse(CallRules.showsSelfViewLarge(notRendering, stage: large))
    }

    func testTheCameraButtonShowsOnALiveCallThatDoesNotRingIn() {
        XCTAssertTrue(CallRules.showsCameraButton(call(.placing)))
        XCTAssertTrue(CallRules.showsCameraButton(call()))
        XCTAssertFalse(CallRules.showsCameraButton(call(.ringingIn, direction: .incoming)))
        XCTAssertFalse(CallRules.showsCameraButton(call(ended)))
    }

    func testTheFlipButtonShowsOnlyWithTheCameraOn() {
        XCTAssertTrue(CallRules.showsFlipButton(cameraOn()))
        var paused = cameraOn()
        paused.isCameraPausedAway = true
        XCTAssertTrue(CallRules.showsFlipButton(paused), "the camera is still chosen on")
        var pending = call()
        pending.camera = .pending
        XCTAssertFalse(CallRules.showsFlipButton(pending))
        XCTAssertFalse(CallRules.showsFlipButton(call()))
    }

    // MARK: - The screen kept awake

    func testTheScreenStaysAwakeWhileALiveCallsScreenShows() {
        XCTAssertFalse(CallRules.keepsScreenAwake(nil, stage: CallStage()))
        XCTAssertTrue(CallRules.keepsScreenAwake(call(), stage: CallStage(), systemRingsAlone: true))
        XCTAssertTrue(CallRules.keepsScreenAwake(call(.placing), stage: CallStage(), systemRingsAlone: true))
        XCTAssertFalse(CallRules.keepsScreenAwake(call(ended), stage: CallStage(), systemRingsAlone: true))
        XCTAssertFalse(CallRules.keepsScreenAwake(call(.ringingIn, direction: .incoming), stage: CallStage(), systemRingsAlone: true), "the system's banner rings, not our screen")
    }

    func testAFoldedCallKeepsTheScreenAwakeOnlyWithVideoInPlay() {
        XCTAssertFalse(CallRules.keepsScreenAwake(call(), stage: folded, systemRingsAlone: true))
        XCTAssertTrue(CallRules.keepsScreenAwake(cameraOn(), stage: folded, systemRingsAlone: true))
        XCTAssertTrue(CallRules.keepsScreenAwake(peerVideo(), stage: pip, systemRingsAlone: true))
    }

    // MARK: - The proximity sensor

    func testTheSensorWatchesOnlyALiveVoiceCallCallKitDoesNotHave() {
        XCTAssertFalse(CallRules.monitorsProximity(nil))
        XCTAssertTrue(CallRules.monitorsProximity(call()))
        XCTAssertTrue(CallRules.monitorsProximity(call(.placing)))
        XCTAssertFalse(CallRules.monitorsProximity(call(.ringingIn, direction: .incoming)))
        XCTAssertFalse(CallRules.monitorsProximity(call(ended)))
        XCTAssertFalse(CallRules.monitorsProximity(cameraOn()), "a video call is looked at")
        XCTAssertFalse(CallRules.monitorsProximity(peerVideo()), "a video call is looked at")
        var known = call()
        known.isKnownToCallKit = true
        XCTAssertFalse(CallRules.monitorsProximity(known), "left to the system")
    }

    func testTheSensorWatchesOnlyWhileTheSoundComesFromTheEarpiece() {
        for route in [CallAudioRoute.speaker, .headset] {
            var voice = call()
            voice.route = route
            XCTAssertFalse(CallRules.monitorsProximity(voice), "\(route)")
        }
    }

    // MARK: - Video beyond the screen

    func testTheSystemsPictureInPictureIsOfferedOnlyForThePeersVideo() {
        XCTAssertFalse(CallRules.offersSystemPiP(nil, stage: CallStage()))
        XCTAssertTrue(CallRules.offersSystemPiP(peerVideo(), stage: CallStage()))
        XCTAssertFalse(CallRules.offersSystemPiP(cameraOn(), stage: CallStage()), "our camera alone")
        XCTAssertFalse(CallRules.offersSystemPiP(peerVideo(.connecting), stage: CallStage()))
    }

    func testTheSystemsPictureInPictureStaysWhileThePeersVideoIsPausedOrHeld() {
        var paused = peerVideo()
        paused.peerMedia.videoMuted = true
        XCTAssertTrue(CallRules.offersSystemPiP(paused, stage: CallStage()))
        XCTAssertFalse(paused.showsPeerVideo, "their picture and a caption instead")
        XCTAssertEqual(paused.peerPauseNote, String(localized: "Call.peer.videoPaused"))
        var held = peerVideo()
        held.peerMedia.held = true
        XCTAssertTrue(CallRules.offersSystemPiP(held, stage: CallStage()))
        XCTAssertEqual(held.peerPauseNote, String(localized: "Call.peer.held"))
        var notYet = peerVideo()
        notYet.isPeerVideoRendering = false
        XCTAssertTrue(CallRules.offersSystemPiP(notYet, stage: CallStage()))
        var gone = peerVideo()
        gone.peerMedia.sendsVideo = false
        XCTAssertFalse(CallRules.offersSystemPiP(gone, stage: CallStage()), "their video ended")
    }

    func testCallKitHearsOfVideoWhileEitherSidesVideoIsInPlay() {
        XCTAssertTrue(CallRules.callKitHasVideo(cameraOn()))
        XCTAssertTrue(CallRules.callKitHasVideo(peerVideo()))
        XCTAssertFalse(CallRules.callKitHasVideo(call()))
    }

    // MARK: - Our camera while the app is away

    func testOurCameraIsHeldOffWhileTheAppIsAwayOnAPhone() {
        XCTAssertTrue(CallRules.sendsCamera(intentOn: true, inFront: true, pausesAway: true))
        XCTAssertFalse(CallRules.sendsCamera(intentOn: true, inFront: false, pausesAway: true))
        XCTAssertFalse(CallRules.sendsCamera(intentOn: false, inFront: true, pausesAway: true))
        XCTAssertTrue(CallRules.sendsCamera(intentOn: true, inFront: false, pausesAway: false), "a Mac's camera goes on with its window away")
        XCTAssertFalse(CallRules.sendsCamera(intentOn: false, inFront: false, pausesAway: false))
    }

    // MARK: - The route

    func testACameraTurnedOnMovesTheEarpieceToTheSpeakerAlone() {
        XCTAssertEqual(CallRules.routeForCameraOn(.receiver), .speaker)
        XCTAssertEqual(CallRules.routeForCameraOn(.speaker), .speaker)
        XCTAssertEqual(CallRules.routeForCameraOn(.headset), .headset)
    }
}

// MARK: - The route, the camera's refusals, the lines an answer rejects

extension CallRulesTests {
    func testTheRouteIsTheEarpieceOnlyWhenItAloneHasTheSound() {
        XCTAssertEqual(CallAudioRoute(outputs: [.builtInReceiver]), .receiver)
        XCTAssertEqual(CallAudioRoute(outputs: [.builtInSpeaker]), .speaker)
        XCTAssertEqual(CallAudioRoute(outputs: []), .speaker, "no route is not at the ear")
        for headset: AVAudioSession.Port in [.headphones, .bluetoothHFP, .bluetoothA2DP, .carAudio, .usbAudio] {
            XCTAssertEqual(CallAudioRoute(outputs: [headset]), .headset, "\(headset)")
        }
        XCTAssertEqual(CallAudioRoute(outputs: [.builtInReceiver, .airPlay]), .headset)
    }

    func testTheSpeakerChosenOffGoesBackToTheEarpieceOrStaysOnAHeadset() {
        XCTAssertEqual(CallAudioRoute.receiver.choosingSpeaker(true), .speaker)
        XCTAssertEqual(CallAudioRoute.speaker.choosingSpeaker(false), .receiver)
        XCTAssertEqual(CallAudioRoute.headset.choosingSpeaker(false), .headset)
    }

    func testTheEnginesReasonsSayWhoRefusedTheCamera() {
        XCTAssertEqual(CallsModel.cameraRefusal("the media backend does not renegotiate"), .engine)
        XCTAssertEqual(CallsModel.cameraRefusal("the session is not established"), .engine)
        XCTAssertEqual(CallsModel.cameraRefusal("the peer refused the content-add (not-acceptable)"), .peer)
        XCTAssertEqual(CallsModel.cameraRefusal("no answer to the content-add"), .peer)
        XCTAssertEqual(CallsModel.cameraRefusal("a renegotiation is under way"), .busy)
    }

    func testAnAnswerRejectsTheLinesWithPortZero() {
        let answer = [
            "v=0", "m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=mid:0",
            "m=video 0 UDP/TLS/RTP/SAVPF 96", "a=mid:1",
            "m=video 9 UDP/TLS/RTP/SAVPF 96", "a=mid:2"
        ].joined(separator: "\r\n")
        XCTAssertEqual(WebRTCWrapper.rejectedMids(answer), ["1"])
    }

    func testTheCameraRunsAwayOnlyInPictureInPictureLetMultitaskAndNotTaken() {
        var away = CallCameraAway()
        XCTAssertFalse(away.runsAway)
        away.systemPiPActive = true
        XCTAssertFalse(away.runsAway, "not let multitask")
        away.multitasking = true
        XCTAssertTrue(away.runsAway)
        away.interrupted = true
        XCTAssertFalse(away.runsAway, "picture in picture put aside or the phone locked")
    }
}
