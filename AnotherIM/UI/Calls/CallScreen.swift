import SwiftUI
import UIKit

/// A one-to-one call over the whole window, drawn from the call's state alone (`CallScreenModel`, `CallRules`).
/// Without video: the peer's picture and name on their colour (or a colour taken from their picture), the phase or
/// the time, the security emoji in a small row that opens their card. With either side's video: the large one fills
/// the screen, zoomed by a pinch, the other one in a small window a finger moves to any corner and a tap swaps; the
/// chrome shrinks to a small white strip on a still shade at the top and one row of buttons at the bottom, and goes
/// by itself a while after the last touch (`CallScreenLayout.autoHidesChrome`) or by a tap on the video, which brings
/// it back. The button that folds the call stands top leading. Notices stand over the buttons.
struct CallScreen: View {
    @ObservedObject var model: CallScreenModel
    let avatars: AvatarService
    var controlsVisible = true
    var securityExpanded = false

    var body: some View {
        if let call = model.call {
            CallScreenFace(model: model, call: call, avatars: avatars, controlsVisible: controlsVisible, securityExpanded: securityExpanded)
                .id(call.id)
        }
    }
}

private struct CallScreenFace: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ObservedObject var model: CallScreenModel
    let call: CallSnapshot
    let avatars: AvatarService
    /// the peer's picture alone redraws the screen, not every other one the service loads
    @ObservedObject private var peerPicture: AvatarSlot

    @State private var controlsVisible: Bool
    @State private var securityExpanded: Bool
    @State private var photoBackground: SharedStyle.Avatar.PhotoBackground?
    @State private var area: CGSize = .zero
    @State private var safeArea = EdgeInsets()
    @State private var headerHeight: CGFloat = 0
    @State private var controlsHeight: CGFloat = 0
    /// a touch on the screen: each one starts the wait before the chrome goes again
    @State private var touches = 0
    /// the peer's video came once on this screen; as it first comes the chrome goes sooner, until a touch
    @State private var peerVideoSeen: Bool
    @State private var peerVideoJustCame = false

    init(model: CallScreenModel, call: CallSnapshot, avatars: AvatarService, controlsVisible: Bool, securityExpanded: Bool) {
        self.model = model
        self.call = call
        self.avatars = avatars
        _peerPicture = ObservedObject(wrappedValue: avatars.slot(for: call.peer, account: call.account))
        _controlsVisible = State(initialValue: controlsVisible)
        _securityExpanded = State(initialValue: securityExpanded)
        _peerVideoSeen = State(initialValue: call.showsPeerVideo)
    }

    var body: some View {
        ZStack {
            ground
            if onVideo {
                CallZoomableVideo(isEnabled: !securityExpanded) {
                    largeVideo
                }
                .onTapGesture(perform: toggleChrome)
                shades
                tile
            }
            chrome
            if securityExpanded, call.security.shows {
                CallSecurityCard(security: call.security, name: call.name, insets: safeArea) {
                    withAnimation(SharedStyle.Motion.fade) { securityExpanded = false }
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
        .task(id: call.peer) {
            await avatars.request(call.peer, account: call.account)
        }
        .task(id: pictureID) {
            photoBackground = picture.flatMap { SharedStyle.Avatar.photoBackground(for: $0) }
        }
        .onChange(of: call.security.shows) { _, shows in
            if !shows { securityExpanded = false }
        }
        .onChange(of: call.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice).post() }
        }
        .onChange(of: call.showsPeerVideo) { _, shows in
            guard shows, !peerVideoSeen else { return }
            peerVideoSeen = true
            peerVideoJustCame = true
        }
        .onChange(of: touches) { peerVideoJustCame = false }
        .onChange(of: autoHides) { _, hides in
            if !hides { controlsVisible = true }
        }
        .task(id: ChromeWait(touches: touches, autoHides: autoHides, shown: controlsVisible, peerVideoJustCame: peerVideoJustCame)) {
            guard autoHides, controlsVisible else { return }
            try? await Task.sleep(for: CallScreenLayout.chromeWait(peerVideoJustCame: peerVideoJustCame))
            guard !Task.isCancelled else { return }
            withAnimation(SharedStyle.Motion.fade) { controlsVisible = false }
        }
    }
}

// MARK: - State

private extension CallScreenFace {
    var peerStyle: SharedStyle.Avatar.Style {
        SharedStyle.Avatar.style(for: call.peer.rawValue)
    }

    var picture: UIImage? {
        avatars.image(for: call.peer, account: call.account)
    }

    var pictureID: ObjectIdentifier? {
        picture.map(ObjectIdentifier.init)
    }

    var ground: Color {
        photoBackground?.color(for: colorScheme) ?? peerStyle.callBackground
    }

    var onVideo: Bool {
        call.showsVideoLook
    }

    var look: CallLook {
        CallLook(onVideo: onVideo, ground: ground)
    }

    /// the header, the buttons and their shades; hidden by a tap over video, never while VoiceOver reads the screen
    var chromeShown: Bool {
        controlsVisible || !onVideo || voiceOver
    }

    var foldAction: (@MainActor () -> Void)? {
        call.isLive && !call.isRingingIn ? model.actions.fold : nil
    }

    var autoHides: Bool {
        CallScreenLayout.autoHidesChrome(call, voiceOver: voiceOver, cardOpen: securityExpanded)
    }

    func toggleChrome() {
        touches += 1
        withAnimation(SharedStyle.Motion.fade) { controlsVisible.toggle() }
    }

    func expandSecurity() {
        withAnimation(SharedStyle.Motion.fade) { securityExpanded = true }
    }
}

// MARK: - Chrome

private extension CallScreenFace {
    var chrome: some View {
        VStack(spacing: 0) {
            CallScreenHeader(call: call, look: look, fold: foldAction, expandSecurity: expandSecurity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                .shown(chromeShown)
            if onVideo {
                Spacer(minLength: SharedStyle.Space.x16)
            } else {
                identity
            }
            notices
            CallScreenButtons(call: call, look: look, accent: peerStyle, actions: model.actions)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                .shown(chromeShown)
        }
        .padding(.top, safeArea.top)
        .padding(.bottom, bottomInset)
        .padding(.leading, safeArea.leading + (onVideo ? SharedStyle.Space.x12 : SharedStyle.Space.x24))
        .padding(.trailing, safeArea.trailing + (onVideo ? SharedStyle.Space.x12 : SharedStyle.Space.x24))
        .simultaneousGesture(TapGesture().onEnded { touches += 1 })
    }

    var bottomInset: CGFloat {
        onVideo ? max(safeArea.bottom + SharedStyle.Space.x8, SharedStyle.Space.x16) : max(safeArea.bottom, SharedStyle.Space.x16) + SharedStyle.Space.x16
    }

    /// from the heights of the header and the buttons, which a fade leaves as they are
    var headerBottom: CGFloat {
        safeArea.top + headerHeight
    }

    var controlsTop: CGFloat {
        area.height - bottomInset - controlsHeight
    }

    /// still: sized by where the strip ends, which a fade leaves as it is. the buttons carry their own discs
    var shades: some View {
        CallScreenShade(solid: headerBottom)
            .opacity(chromeShown ? 1 : 0)
    }

    /// the picture shrinks, then goes, where the name, the facts and the buttons need the room
    var identity: some View {
        ViewThatFits(in: .vertical) {
            peerIdentity(picture: CallMetrics.picture)
            peerIdentity(picture: (CallMetrics.picture * 2 / 3).rounded())
            peerIdentity(picture: nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func peerIdentity(picture: CGFloat?) -> some View {
        VStack(spacing: SharedStyle.Space.x6) {
            if let picture {
                CallPeerPicture(avatars: avatars, peer: call.peer, account: call.account, name: call.name, size: picture)
                    .padding(.bottom, SharedStyle.Space.x16)
            }
            peerTitle
                .font(SharedStyle.Fonts.largeTitle.weight(.semibold))
                .foregroundStyle(look.ink)
            if let address = call.address {
                Text(address)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(look.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            CallScreenFacts(call: call, look: look, expandSecurity: expandSecurity)
        }
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Space.x16)
    }

    /// an address with no name in two lines on a phone, the local part over the domain; each shrinks, then gives up
    /// its middle. a wide window keeps it on one line while it fits
    @ViewBuilder
    var peerTitle: some View {
        if call.name == call.peer.rawValue, let localpart = call.peer.localpart {
            let split = VStack(spacing: 0) {
                titleLine(Text(localpart))
                titleLine(Text(verbatim: "@\(call.peer.domain)"))
            }
            Group {
                if sizeClass == .regular {
                    ViewThatFits(in: .horizontal) {
                        Text(call.name).lineLimit(1)
                        split
                    }
                } else {
                    split
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            titleLine(Text(call.name))
        }
    }

    func titleLine(_ text: Text) -> some View {
        text
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .truncationMode(.middle)
    }

    /// a notice from the calls (why our camera stays off among them), gone by itself or by a tap, over the buttons
    var notices: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            if let notice = call.notice {
                Button {
                    model.actions.dismissNotice()
                } label: {
                    banner(notice)
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Call.notice.dismiss", defaultValue: "Hides the notice"))
            }
        }
        .padding(.bottom, SharedStyle.Space.x16)
        .animation(SharedStyle.Motion.fade, value: call.notice)
    }

    func banner(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.OverMedia.ink)
            .multilineTextAlignment(.center)
            .padding(SharedStyle.Label.chip)
            .background(SharedStyle.Colors.OverMedia.shade.opacity(CallMetrics.shade), in: Capsule())
            .transition(.opacity)
    }
}

// MARK: - Video

private extension CallScreenFace {
    /// ours fills the screen when chosen, or while the peer's does not show
    var selfLarge: Bool {
        CallRules.showsSelfViewLarge(call, stage: model.stage) || !call.showsPeerVideo
    }

    var hasTile: Bool {
        call.showsPeerVideo && call.isCameraOn
    }

    @ViewBuilder
    var largeVideo: some View {
        if selfLarge {
            model.video.mine(call.isSelfViewMirrored)
        } else {
            model.video.peer()
        }
    }

    var tileInsets: EdgeInsets {
        CallScreenLayout.tileInsets(area: area, safeArea: safeArea, headerBottom: headerBottom, controlsTop: controlsTop, chromeShown: chromeShown)
    }

    @ViewBuilder
    var tile: some View {
        if hasTile, let size = CallScreenLayout.tileSize(area: area, insets: tileInsets) {
            CallVideoTile(insets: tileInsets, corner: $model.stage.tileCorner, size: size, swap: swapVideos) {
                if selfLarge {
                    model.video.peer()
                } else {
                    model.video.mine(call.isSelfViewMirrored)
                }
            }
        }
    }

    func swapVideos() {
        withAnimation(SharedStyle.Motion.bar) { model.stage.isSelfViewLarge = !selfLarge }
    }
}

private extension View {
    /// the chrome fades out where it stands: what is laid out around it stays put
    func shown(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}

/// what the wait before the chrome goes hangs on: a new touch, or a change of whether it may go or shows, starts it
/// again
private struct ChromeWait: Equatable {
    let touches: Int
    let autoHides: Bool
    let shown: Bool
    let peerVideoJustCame: Bool
}
