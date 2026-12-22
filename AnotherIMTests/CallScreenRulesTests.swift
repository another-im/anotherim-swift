import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The call screen's rules apart from its layout: the bar's room, the self-view's mirror, the small video's corner
/// after a throw, the pinch's zoom, the security row, the call's time and the peer's notes. The layout's are
/// CallScreenLayoutTests', the model's CallRulesTests'.
@MainActor
final class CallScreenRulesTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    private func call(_ phase: CallPhase = .live) -> CallSnapshot {
        CallSnapshot(id: "tk-1", callKitID: UUID(), account: account, peer: contact, name: "Ann", direction: .outgoing, phase: phase)
    }

    func testTheBarsRoomIsItsFrameAndGoesWithIt() {
        let room = CallWindowRoom()
        room.place(.bar, CGRect(x: 0, y: 47, width: 390, height: 44))
        XCTAssertEqual(room.bar, CGRect(x: 0, y: 47, width: 390, height: 44))
        room.place(.bar, nil)
        XCTAssertNil(room.bar)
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
        var sealed = CallSecurity()
        XCTAssertFalse(sealed.shows)
        sealed.encryption = "omemo"
        XCTAssertTrue(sealed.shows)
        let compared = CallSecurity(sas: [CallSASEmoji(emoji: "🐶", name: "Dog")])
        XCTAssertTrue(compared.shows)
    }

    func testAnEmojiWithNoNameIsReadAsItself() {
        let gateway = CallSecurity(sas: [CallSASEmoji(emoji: "🐶", name: "Dog"), CallSASEmoji(emoji: "🔑", name: "")])
        XCTAssertTrue(gateway.words.hasSuffix("Dog, 🔑"))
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

// MARK: - The peer's notes

extension CallScreenRulesTests {
    func testPictureInPictureCaptionsOnlyAHoldOrAPausedVideo() {
        var peer = call()
        peer.peerMedia.sendsVideo = true
        peer.peerMedia.audioMuted = true
        XCTAssertNil(peer.peerPauseNote, "the microphone is the screen's to say")
        XCTAssertNotNil(peer.peerNote)
        peer.peerMedia.videoMuted = true
        let paused = peer.peerPauseNote
        XCTAssertNotNil(paused)
        XCTAssertNotEqual(paused, peer.peerNote)
        XCTAssertTrue(peer.peerNote?.hasPrefix(paused ?? "-") == true)
        peer.peerMedia.held = true
        XCTAssertNotEqual(peer.peerPauseNote, paused, "on hold comes first")
        XCTAssertEqual(peer.peerPauseNote, peer.peerNote)
        var voice = call()
        voice.peerMedia.videoMuted = true
        XCTAssertNil(voice.peerPauseNote, "no video line, nothing paused")
    }
}

// MARK: - The call's window

extension CallScreenRulesTests {
    func testTheStatusBarIsLightOverTheBarAndTheVideoAndTheAppearancesWithTheVoiceLook() {
        let none = CallWindowLook(call: nil, stage: CallStage())
        XCTAssertEqual(none.surface, .none)
        let voice = CallWindowLook(call: call(), stage: CallStage())
        XCTAssertEqual(voice.surface, .screen)
        XCTAssertFalse(voice.lightStatusBar, "the voice look follows the appearance")
        var ours = call()
        ours.camera = .on
        XCTAssertTrue(CallWindowLook(call: ours, stage: CallStage()).lightStatusBar)
        var theirs = call()
        theirs.isPeerVideoRendering = true
        XCTAssertTrue(CallWindowLook(call: theirs, stage: CallStage()).lightStatusBar)
        for fold in [CallFold.bar, .pip] {
            let folded = CallWindowLook(call: call(), stage: CallStage(fold: fold))
            XCTAssertEqual(folded.surface, .bar)
            XCTAssertTrue(folded.lightStatusBar, "white on the green")
        }
        var ended = call(.ended(CallEnd(outcome: .ended, reason: "", failed: false, at: Date())))
        ended.camera = .on
        XCTAssertFalse(CallWindowLook(call: ended, stage: CallStage()).lightStatusBar, "an end on the peer's colour")
        var ringing = call(.ringingIn)
        ringing.isKnownToCallKit = true
        XCTAssertEqual(CallWindowLook(call: ringing, stage: CallStage(), systemRingsAlone: true).surface, .none)
        XCTAssertFalse(CallWindowLook(call: ringing, stage: CallStage(), systemRingsAlone: false).lightStatusBar)
    }
}
