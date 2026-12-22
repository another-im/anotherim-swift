import SwiftUI

/// The call's screen's measures worked out from the state and the sizes of its parts, apart from any view.
enum CallScreenLayout {
    /// between the small video and what it keeps clear of
    static let tileGap = SharedStyle.Space.x12
    /// below this the small video is no picture of anyone: it goes rather than covers the header or the buttons
    static let tileLeast: CGFloat = 72

    /// the corners keep clear of the safe area, and while they show of the header (down to its bottom edge) and of
    /// the buttons (up from their top edge): from where these stand, which a show or a hide (a fade) leaves as it is
    static func tileInsets(area: CGSize, safeArea: EdgeInsets, headerBottom: CGFloat, controlsTop: CGFloat, chromeShown: Bool) -> EdgeInsets {
        let top = chromeShown ? max(headerBottom, safeArea.top) : safeArea.top
        let bottom = chromeShown ? max(area.height - controlsTop, safeArea.bottom) : safeArea.bottom
        return EdgeInsets(
            top: top + tileGap,
            leading: safeArea.leading + SharedStyle.Space.x16,
            bottom: bottom + tileGap,
            trailing: safeArea.trailing + SharedStyle.Space.x16
        )
    }

    /// the small video's size: as it is where it fits between the insets, smaller where it does not, nil where it
    /// would be smaller than `tileLeast`
    static func tileSize(area: CGSize, insets: EdgeInsets, full: CGSize = CallMetrics.pictureInPicture) -> CGSize? {
        let room = CGSize(width: area.width - insets.leading - insets.trailing, height: area.height - insets.top - insets.bottom)
        let scale = min(1, room.width / full.width, room.height / full.height)
        let size = CGSize(width: (full.width * scale).rounded(.down), height: (full.height * scale).rounded(.down))
        return size.height >= tileLeast ? size : nil
    }

    /// the strip over video grows with the text size no further than this, as a bar does: past it the name and the
    /// time took the strip's whole width at the accessibility sizes. the voice look grows all the way
    static let stripTypeCap = DynamicTypeSize.xxxLarge

    /// a word under a round button: at the accessibility sizes it would be wider than the button and break in the
    /// middle, so it goes (the button still says it to VoiceOver)
    static func showsCaptions(_ size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }

    /// over video the chrome goes by itself a while after the last touch, but not while the camera is coming on, a
    /// notice waits to be read, the security card is open or VoiceOver reads the screen; never in a voice call or
    /// before the call is live
    static func autoHidesChrome(_ call: CallSnapshot, voiceOver: Bool, cardOpen: Bool) -> Bool {
        call.phase == .live && call.videoInPlay && call.camera != .pending && call.notice == nil && !voiceOver && !cardOpen
    }

    /// how long the chrome stays before it goes by itself: a short while as the peer's video first comes, longer
    /// after a touch
    static func chromeWait(peerVideoJustCame: Bool) -> Duration {
        peerVideoJustCame ? CallMetrics.chromeFirstSightDelay : CallMetrics.chromeHideDelay
    }

    /// a shade from the screen's edge as distances from it (points) and the black's opacity there: at full strength
    /// over `solid` points (the strip), then eased out to nothing over `fade` points past it: flat at both ends of the
    /// ease so no edge shows, most of the fall early so the faint tail costs little of the picture, in steps close
    /// enough that no band shows
    static func shadeProfile(solid: CGFloat, fade: CGFloat, strength: Double) -> [(distance: CGFloat, opacity: Double)] {
        let steps = 20
        return [(0, strength)] + (0...steps).map { step in
            let along = Double(step) / Double(steps)
            let left = 1 - along * along * (3 - 2 * along)
            return (solid + fade * along, strength * left * left)
        }
    }

    /// the shade's opacity at a distance from the edge, as the gradient draws it between its stops
    static func shadeOpacity(at distance: CGFloat, solid: CGFloat, fade: CGFloat, strength: Double) -> Double {
        let profile = shadeProfile(solid: solid, fade: fade, strength: strength)
        guard let after = profile.firstIndex(where: { $0.distance >= distance }) else { return 0 }
        guard after > 0 else { return profile[0].opacity }
        let low = profile[after - 1]
        let high = profile[after]
        let span = high.distance - low.distance
        return span > 0 ? low.opacity + (high.opacity - low.opacity) * Double((distance - low.distance) / span) : high.opacity
    }

    static func shadeStops(solid: CGFloat, fade: CGFloat, strength: Double) -> [Gradient.Stop] {
        let total = max(1, solid + fade)
        return shadeProfile(solid: solid, fade: fade, strength: strength).map {
            Gradient.Stop(color: SharedStyle.Colors.OverMedia.shade.opacity($0.opacity), location: $0.distance / total)
        }
    }
}
