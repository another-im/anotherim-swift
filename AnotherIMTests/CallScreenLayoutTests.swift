import SwiftUI
import UIKit
import XCTest
@testable import AnotherIM

/// The call's screen's measures: where the small video may stand against the header and the buttons, how it shrinks
/// or goes where it has no room, the words under the buttons at large text and the shades over video.
final class CallScreenLayoutTests: XCTestCase {
    private let phone = CGSize(width: 440, height: 956)
    private let safeArea = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)

    func testTheTopCornersStandBelowTheHeadersBottomEdge() {
        let insets = CallScreenLayout.tileInsets(area: phone, safeArea: safeArea, headerBottom: 230, controlsTop: 700, chromeShown: true)
        let layout = CallTileLayout(area: phone, insets: insets, tile: CallMetrics.pictureInPicture)
        for corner in [CallTileCorner.topLeading, .topTrailing] {
            XCTAssertGreaterThanOrEqual(layout.origin(corner).y, 230 + CallScreenLayout.tileGap, "\(corner)")
        }
    }

    func testTheBottomCornersStandAboveTheButtonsTopEdge() {
        let insets = CallScreenLayout.tileInsets(area: phone, safeArea: safeArea, headerBottom: 230, controlsTop: 700, chromeShown: true)
        let layout = CallTileLayout(area: phone, insets: insets, tile: CallMetrics.pictureInPicture)
        for corner in [CallTileCorner.bottomLeading, .bottomTrailing] {
            XCTAssertLessThanOrEqual(layout.origin(corner).y + CallMetrics.pictureInPicture.height, 700 - CallScreenLayout.tileGap, "\(corner)")
        }
        XCTAssertEqual(layout.origin(.bottomTrailing).x, phone.width - SharedStyle.Space.x16 - CallMetrics.pictureInPicture.width)
    }

    func testWithTheChromeHiddenTheCornersKeepOnlyTheSafeArea() {
        let insets = CallScreenLayout.tileInsets(area: phone, safeArea: safeArea, headerBottom: 230, controlsTop: 700, chromeShown: false)
        XCTAssertEqual(insets.top, safeArea.top + CallScreenLayout.tileGap)
        XCTAssertEqual(insets.bottom, safeArea.bottom + CallScreenLayout.tileGap)
    }

    func testTheTileKeepsItsSizeWhereItFits() {
        let insets = EdgeInsets(top: 300, leading: 16, bottom: 300, trailing: 16)
        XCTAssertEqual(CallScreenLayout.tileSize(area: phone, insets: insets), CallMetrics.pictureInPicture)
    }

    func testTheTileShrinksBetweenATallHeaderAndTallButtons() throws {
        let insets = EdgeInsets(top: 400, leading: 16, bottom: 450, trailing: 16)
        let size = try XCTUnwrap(CallScreenLayout.tileSize(area: phone, insets: insets))
        XCTAssertLessThanOrEqual(size.height, 106)
        XCTAssertEqual(size.width / size.height, CallMetrics.pictureInPicture.width / CallMetrics.pictureInPicture.height, accuracy: 0.02)
    }

    func testTheTileGoesRatherThanCoverTheHeaderOrTheButtons() {
        let insets = EdgeInsets(top: 450, leading: 16, bottom: 450, trailing: 16)
        XCTAssertNil(CallScreenLayout.tileSize(area: phone, insets: insets))
    }

    func testTheWordsUnderTheButtonsGoAtTheAccessibilitySizesAlone() {
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            XCTAssertTrue(CallScreenLayout.showsCaptions(size), "\(size)")
        }
        for size in [DynamicTypeSize.accessibility1, .accessibility5] {
            XCTAssertFalse(CallScreenLayout.showsCaptions(size), "\(size)")
        }
    }

    func testTheShadeIsFullOverTheStripAndClearPastIt() {
        let solid: CGFloat = 106
        XCTAssertEqual(CallScreenLayout.shadeOpacity(at: 0, solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade), CallMetrics.shade)
        XCTAssertEqual(CallScreenLayout.shadeOpacity(at: solid, solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade), CallMetrics.shade)
        XCTAssertEqual(CallScreenLayout.shadeOpacity(at: solid + CallMetrics.shadeFade, solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade), 0)
        XCTAssertEqual(CallScreenLayout.shadeOpacity(at: solid + 200, solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade), 0)
        let stops = CallScreenLayout.shadeStops(solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade)
        XCTAssertEqual(stops.last?.location, 1)
        XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
    }

    /// on a white picture the shade's end shows no edge: flat where it leaves the strip and where it reaches clear,
    /// and no step between two stops a band would show at
    func testTheShadeEasesOutWithNoEdgeOrBand() {
        let solid: CGFloat = 106
        let profile = CallScreenLayout.shadeProfile(solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade)
        XCTAssertGreaterThanOrEqual(CallMetrics.shadeFade, 48)
        let steps = zip(profile, profile.dropFirst()).map { $0.opacity - $1.opacity }
        XCTAssertTrue(steps.allSatisfy { $0 >= 0 }, "it only lightens")
        XCTAssertLessThanOrEqual(steps.max() ?? 1, 0.06, "no band")
        let fade = Array(steps.dropFirst())
        XCTAssertLessThan(fade.first ?? 1, (fade.max() ?? 0) / 4, "flat as it leaves the strip")
        XCTAssertLessThan(fade.last ?? 1, (fade.max() ?? 0) / 4, "flat as it reaches clear")
    }

    // MARK: - Contrast over a white picture

    /// the strip's words, the name, the time and the peer's note, stand between the safe area and the strip's bottom
    /// edge; on a pure white picture under the black shade they keep 4.5:1 (small text) all the way down
    func testTheStripsSmallWordsKeepFourAndAHalfToOneOnWhite() {
        let safeTop: CGFloat = 62
        let stripBottom: CGFloat = safeTop + SharedStyle.Size.hitTarget + 18
        for distance in stride(from: safeTop, through: stripBottom, by: 2) {
            let shade = CallScreenLayout.shadeOpacity(at: distance, solid: stripBottom, fade: CallMetrics.shadeFade, strength: CallMetrics.shade)
            let ground = Self.over(white: 1, black: shade)
            XCTAssertGreaterThanOrEqual(Self.contrast(1, ground), 4.5, "at \(distance)")
        }
        let ground = Self.over(white: 1, black: CallMetrics.shade)
        print("call shade \(CallMetrics.shade) on white: backdrop \(ground), white text \(Self.contrast(1, ground)):1")
    }

    /// a round button at rest over video stands on no shade: its own wash keeps its white glyph at 3:1 on a pure
    /// white picture and shows as a disc on a black one
    func testAButtonsGlyphKeepsThreeToOneOnWhiteAndItsDiscShowsOnBlack() throws {
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(UIColor(SharedStyle.Colors.OverMedia.wash).getWhite(&white, alpha: &alpha))
        let onWhite = 1 * (1 - alpha) + white * alpha
        let onBlack = white * alpha
        XCTAssertGreaterThanOrEqual(Self.contrast(1, onWhite), 3)
        XCTAssertGreaterThanOrEqual(Self.contrast(onBlack, 0), 1.3, "a disc on black")
        print("call button wash on white: \(onWhite), glyph \(Self.contrast(1, onWhite)):1; on black \(onBlack), disc \(Self.contrast(onBlack, 0)):1")
    }

    func testTheShadeIsPureBlackSoABlackPictureShowsNone() {
        var white: CGFloat = 1
        var alpha: CGFloat = 0
        XCTAssertTrue(UIColor(SharedStyle.Colors.OverMedia.shade).getWhite(&white, alpha: &alpha))
        XCTAssertEqual(white, 0)
    }

    /// a white picture's grey under a black wash of `black`, as the views blend in the display's (gamma) values
    private static func over(white: CGFloat, black: Double) -> CGFloat {
        white * (1 - black)
    }

    /// wcag 2's contrast between two greys given as gamma values
    private static func contrast(_ first: CGFloat, _ second: CGFloat) -> Double {
        func luminance(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    // MARK: - The chrome going by itself

    private func liveVideo() -> CallSnapshot {
        // swiftlint:disable:next force_try
        var call = CallSnapshot(id: "tk", callKitID: UUID(), account: try! BareJID("me@example.org"), peer: try! BareJID("ann@example.org"), name: "Ann", direction: .outgoing, phase: .live)
        call.camera = .on
        return call
    }

    func testTheChromeGoesByItselfOverALiveVideo() {
        XCTAssertTrue(CallScreenLayout.autoHidesChrome(liveVideo(), voiceOver: false, cardOpen: false))
    }

    func testTheChromeStaysWhileSomethingWaitsForTheEyeOrTheHand() {
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(liveVideo(), voiceOver: true, cardOpen: false), "voiceover")
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(liveVideo(), voiceOver: false, cardOpen: true), "the card")
        var pending = liveVideo()
        pending.isPeerVideoRendering = true
        pending.camera = .pending
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(pending, voiceOver: false, cardOpen: false), "camera coming on")
        var notice = liveVideo()
        notice.notice = "weak"
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(notice, voiceOver: false, cardOpen: false), "a notice")
        var refused = liveVideo()
        refused.isPeerVideoRendering = true
        refused.camera = .refused(.busy)
        refused.notice = "Camera didn't turn on. Try again"
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(refused, voiceOver: false, cardOpen: false), "a refusal's notice")
        refused.notice = nil
        XCTAssertTrue(CallScreenLayout.autoHidesChrome(refused, voiceOver: false, cardOpen: false), "the refusal said and gone")
    }

    func testTheChromeGoesSoonerAsThePeersVideoFirstComes() {
        XCTAssertEqual(CallScreenLayout.chromeWait(peerVideoJustCame: true), .seconds(2))
        XCTAssertEqual(CallScreenLayout.chromeWait(peerVideoJustCame: false), .seconds(5))
    }

    func testTheChromeStaysInAVoiceCallAndBeforeTheCallIsLive() {
        var voice = liveVideo()
        voice.camera = .off
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(voice, voiceOver: false, cardOpen: false))
        var connecting = liveVideo()
        connecting.phase = .connecting
        XCTAssertFalse(CallScreenLayout.autoHidesChrome(connecting, voiceOver: false, cardOpen: false))
    }
}
