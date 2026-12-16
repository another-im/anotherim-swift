import SwiftUI
import UIKit

/// A one-to-one call over the whole window. A voice call: the peer's picture and name on their colour (or a colour
/// taken from their picture), the state or the time, the security emoji in a small row that opens their card; a video
/// call: their camera filling the screen, zoomed by a pinch, and ours in a small window that a finger moves to any
/// corner and a tap swaps with it, the bars hidden by a tap on the video. Under it the round buttons with their words:
/// Speaker, Mute, Video, Flip and End; Decline and Answer while it rings; Retry and Close once it is over. Over it,
/// top leading, the button that folds the call into the bar over the app. A notice from the calls slides in at the top.
struct CallScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var calls: CallsModel
    let call: ActiveCall
    let avatars: AvatarService
    /// the peer's picture alone redraws the screen, not every other one the service loads
    @ObservedObject private var peerPicture: AvatarSlot

    @State private var controlsVisible = true
    @State private var securityExpanded = false
    @State private var photoBackground: SharedStyle.Avatar.PhotoBackground?
    @State private var screenHeight: CGFloat = 0
    @State private var safeArea = EdgeInsets()
    @State private var topBarHeight: CGFloat = 0
    @State private var controlsHeight: CGFloat = 0
    @State private var identityHeight: CGFloat = 0

    init(calls: CallsModel, call: ActiveCall, avatars: AvatarService) {
        _calls = ObservedObject(wrappedValue: calls)
        self.call = call
        self.avatars = avatars
        _peerPicture = ObservedObject(wrappedValue: avatars.slot(for: call.peer, account: call.account))
    }

    var body: some View {
        ZStack {
            if call.isVideo {
                videoSurface
            } else {
                ground.overlay { identity(size: pictureSize(CallMetrics.picture)) }
            }
            VStack(spacing: 0) {
                if chromeVisible {
                    topBar
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topBarHeight = $0 }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                if chromeVisible {
                    controls
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, SharedStyle.Space.x24)
            .padding(.top, safeArea.top)
            .padding(.bottom, SharedStyle.Space.x20)
            if securityExpanded {
                CallSecurityCard(call: call, insets: safeArea) {
                    withAnimation(SharedStyle.Motion.fade) { securityExpanded = false }
                }
                .transition(.opacity)
            }
            if let notice = calls.notice {
                VStack {
                    noticeBanner(notice)
                    Spacer()
                }
                .padding(.top, SharedStyle.Space.x48)
                .padding(.horizontal, SharedStyle.Space.x24)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(ground)
        .ignoresSafeArea()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
        .contentShape(Rectangle())
        .task(id: call.id) {
            await avatars.request(call.peer, account: call.account)
        }
        .task(id: pictureID) {
            photoBackground = picture.flatMap { SharedStyle.Avatar.photoBackground(for: $0) }
        }
        .onChange(of: call.showsSecurity) { _, shows in
            if !shows { securityExpanded = false }
        }
        .onTapGesture {
            guard liveVideo, !call.isEndingOrFinished else { return }
            withAnimation(SharedStyle.Motion.fade) { controlsVisible.toggle() }
        }
    }
}

// MARK: - Surfaces

private extension CallScreen {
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

    /// a camera fills the screen: the bars go white over it and hide by a tap
    var liveVideo: Bool {
        call.isVideo && (selfViewLarge || call.isRemoteVideoReady)
    }

    var selfViewLarge: Bool {
        CallPresentation.showsSelfViewLarge(call, swapped: calls.isSelfViewSwapped)
    }

    /// the peer's colour is the ground, not a camera
    var onColour: Bool {
        !liveVideo
    }

    /// the bars and the buttons; hidden by a tap over a live camera only
    var chromeVisible: Bool {
        controlsVisible || !liveVideo || call.isEndingOrFinished
    }

    var canMinimise: Bool {
        call.isLive && !call.isIncomingRinging
    }

    /// the fold button and, over a live camera, the name, the time and the security row
    var topBar: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            if canMinimise {
                HStack {
                    KitBarButton(
                        systemImage: "chevron.down",
                        label: String(localized: "Muc2.voice.fold", defaultValue: "Hide the call"),
                        tint: onColour ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Shape.white,
                        action: calls.minimise
                    )
                    Spacer()
                }
            }
            if liveVideo {
                videoHeader
            }
        }
    }

    var videoHeader: some View {
        VStack(spacing: SharedStyle.Space.x6) {
            Text(call.name)
                .font(SharedStyle.Fonts.title2.weight(.semibold))
                .lineLimit(1)
            CallStatusLabel(call: call)
                .font(SharedStyle.Fonts.subheadline.monospacedDigit())
                .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))
            if let note = call.peerNote {
                Text(note)
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))
            }
            CallSecurityKey(call: call, tint: SharedStyle.Colors.Shape.white, expand: expandSecurity)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(SharedStyle.Colors.Shape.white)
    }

    func expandSecurity() {
        withAnimation(SharedStyle.Motion.fade) { securityExpanded = true }
    }

    /// two thirds of the picture on a short phone, where the name and the buttons need the room
    func pictureSize(_ size: CGFloat) -> CGFloat {
        screenHeight > 0 && screenHeight < CallMetrics.shortScreen ? (size * 2 / 3).rounded() : size
    }

    var identityLift: CGFloat {
        Self.identityLift(screen: screenHeight, identity: identityHeight, controls: controlsHeight, top: safeArea.top + topBarHeight)
    }

    func identity(size: CGFloat) -> some View {
        VStack(spacing: SharedStyle.Space.x24) {
            CallPeerPicture(avatars: avatars, peer: call.peer, account: call.account, name: call.name, size: size)
            VStack(spacing: SharedStyle.Space.x6) {
                peerTitle
                    .font(SharedStyle.Fonts.largeTitle.weight(.semibold))
                    .multilineTextAlignment(.center)
                CallStatusLabel(call: call)
                    .font(SharedStyle.Fonts.subheadline.monospacedDigit())
                    .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.62))
                if let note = call.peerNote, call.isLive {
                    Text(note)
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.62))
                }
                if !call.warning.isEmpty, call.isLive {
                    Text(call.warning)
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.5))
                        .multilineTextAlignment(.center)
                }
            }
            CallSecurityKey(call: call, tint: SharedStyle.Colors.Text.main, expand: expandSecurity)
        }
        .padding(.horizontal, SharedStyle.Space.x32)
        .foregroundStyle(SharedStyle.Colors.Text.main)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { identityHeight = $0 }
        .offset(y: -identityLift)
    }

    /// an address with no name in two lines, the local part over the domain
    @ViewBuilder
    var peerTitle: some View {
        if call.name == call.peer.rawValue, let localpart = call.peer.localpart {
            VStack(spacing: 0) {
                Text(localpart)
                    .lineLimit(1)
                Text(verbatim: "@\(call.peer.domain)")
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(call.name)
                .lineLimit(1)
        }
    }

    func noticeBanner(_ text: String) -> some View {
        Button {
            calls.dismissNotice()
        } label: {
            Text(text)
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Shape.white)
                .multilineTextAlignment(.center)
                .padding(SharedStyle.Label.chip)
                .background(SharedStyle.Colors.Shape.black.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(String(localized: "Call.notice.dismiss", defaultValue: "Hides the notice"))
    }

    var videoSurface: some View {
        ZStack {
            CallZoomableVideo(isEnabled: liveVideo && !securityExpanded) {
                fullscreenVideo
            }
            if hasPictureInPicture {
                CallVideoTile(insets: tileInsets, corner: $calls.selfViewCorner, swap: swapVideos) {
                    pictureInPicture
                }
            }
        }
    }

    func swapVideos() {
        withAnimation(SharedStyle.Motion.bar) { calls.isSelfViewSwapped = CallPresentation.showsSelfViewLarge(call, swapped: !selfViewLarge) }
    }

    var tileInsets: EdgeInsets {
        Self.tileInsets(safeArea: safeArea, topBar: chromeVisible ? topBarHeight : 0, controls: chromeVisible ? controlsHeight : 0)
    }

    @ViewBuilder
    var fullscreenVideo: some View {
        if selfViewLarge {
            localVideo
        } else if call.isRemoteVideoReady {
            WebRTCRenderView(registry: calls.rendererRegistry, kind: .remote, mirrored: false)
        } else {
            ground.overlay { identity(size: pictureSize(CallMetrics.videoPicture)) }
        }
    }

    @ViewBuilder
    var pictureInPicture: some View {
        if selfViewLarge, call.isRemoteVideoReady {
            WebRTCRenderView(registry: calls.rendererRegistry, kind: .remote, mirrored: false)
        } else {
            localVideo
        }
    }

    @ViewBuilder
    var localVideo: some View {
        if call.isLocalVideoAvailable, call.isVideoEnabled {
            WebRTCRenderView(registry: calls.rendererRegistry, kind: .local, mirrored: call.isSelfViewMirrored)
        } else {
            SharedStyle.Colors.Shape.black.opacity(0.8)
                .overlay {
                    Image(systemName: "video.slash.fill")
                        .font(SharedStyle.Fonts.title)
                        .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.65))
                        .accessibilityHidden(true)
                }
        }
    }

    var hasPictureInPicture: Bool {
        selfViewLarge ? call.isRemoteVideoReady : call.isLocalVideoAvailable
    }
}

// MARK: - Buttons

private extension CallScreen {
    @ViewBuilder
    var controls: some View {
        if call.isEndingOrFinished {
            endedControls
        } else if call.isIncomingRinging {
            ringingControls
        } else {
            liveControls
        }
    }

    var captionColour: Color {
        onColour ? SharedStyle.Colors.Text.main.opacity(0.7) : SharedStyle.Colors.Shape.white
    }

    var ringingControls: some View {
        VStack(spacing: SharedStyle.Space.x24) {
            secondaryControls(includesFlip: false)
            HStack(alignment: .top, spacing: SharedStyle.Space.x48) {
                CallRoundButton(
                    systemImage: "xmark", title: String(localized: .callActionDecline), side: CallMetrics.primary,
                    fill: SharedStyle.Colors.Status.red.opacity(0.14), ink: SharedStyle.Colors.Status.red, caption: captionColour
                ) {
                    calls.reject(sid: call.id)
                }
                CallRoundButton(
                    systemImage: "checkmark", title: String(localized: .callActionAnswer), side: CallMetrics.primary,
                    fill: peerStyle.ink, ink: peerStyle.fill, caption: captionColour
                ) {
                    calls.accept(sid: call.id)
                }
            }
        }
        .padding(.bottom, SharedStyle.Space.x24)
    }

    var liveControls: some View {
        VStack(spacing: SharedStyle.Space.x24) {
            secondaryControls(includesFlip: true)
            CallRoundButton(
                systemImage: "phone.down.fill", title: String(localized: .callActionEnd), side: CallMetrics.primary,
                fill: onColour ? SharedStyle.Colors.Status.red.opacity(0.14) : SharedStyle.Colors.Status.red,
                ink: onColour ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Shape.white,
                caption: captionColour,
                action: calls.hangUp
            )
        }
        .padding(.bottom, SharedStyle.Space.x24)
    }

    /// four buttons a side apart are wider than a 320 point screen: there they close up
    func secondaryControls(includesFlip: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            secondaryRow(includesFlip: includesFlip, spacing: SharedStyle.Space.x24)
            secondaryRow(includesFlip: includesFlip, spacing: SharedStyle.Space.x8)
        }
    }

    func secondaryRow(includesFlip: Bool, spacing: CGFloat) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            control(call.isSpeakerEnabled ? "speaker.wave.3.fill" : "speaker.wave.2.fill", String(localized: .callActionSpeaker), selected: call.isSpeakerEnabled, action: calls.toggleSpeaker)
            control(call.isMuted ? "mic.slash.fill" : "mic.fill", String(localized: .callActionMute), selected: call.isMuted, action: calls.toggleMute)
            if call.isVideo {
                control(call.isVideoEnabled ? "video.fill" : "video.slash.fill", String(localized: .callActionVideo), selected: call.isVideoEnabled, action: calls.toggleVideo)
                if includesFlip {
                    control("camera.rotate.fill", String(localized: .callActionFlip), selected: false, action: calls.switchCamera)
                }
            }
        }
    }

    /// on the peer's colour a quiet wash, the glyph stronger while on; over video white, inverted while on
    func control(_ systemImage: String, _ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        CallRoundButton(
            systemImage: systemImage,
            title: title,
            fill: onColour || !selected ? SharedStyle.Colors.Shape.white.opacity(0.16) : SharedStyle.Colors.Shape.white,
            ink: onColour ? SharedStyle.Colors.Text.main.opacity(selected ? 0.9 : 0.55) : (selected ? SharedStyle.Colors.Shape.black : SharedStyle.Colors.Shape.white),
            caption: captionColour,
            action: action
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var endedControls: some View {
        VStack(spacing: SharedStyle.Space.x20) {
            Text(call.finishText)
                .font(SharedStyle.Fonts.headline)
                .multilineTextAlignment(.center)
            if call.state == .failed, !call.endReason.isEmpty {
                Text(call.endReason)
                    .font(SharedStyle.Fonts.footnote)
                    .opacity(0.7)
                    .multilineTextAlignment(.center)
            }
            HStack(alignment: .top, spacing: SharedStyle.Space.x48) {
                if call.direction == .outgoing, call.outcome != .ended {
                    CallRoundButton(
                        systemImage: "arrow.clockwise", title: String(localized: .callActionRetry), side: CallMetrics.primary,
                        fill: onColour ? peerStyle.ink : SharedStyle.Colors.Shape.white,
                        ink: onColour ? peerStyle.fill : SharedStyle.Colors.Shape.black,
                        caption: captionColour,
                        action: calls.retry
                    )
                }
                CallRoundButton(
                    systemImage: "xmark", title: String(localized: .callActionClose), side: CallMetrics.primary,
                    fill: SharedStyle.Colors.Shape.white.opacity(0.16),
                    ink: onColour ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Shape.white,
                    caption: captionColour,
                    action: calls.closeFinished
                )
            }
        }
        .padding(.horizontal, SharedStyle.Space.x20)
        .padding(.bottom, SharedStyle.Space.x32)
        .foregroundStyle(onColour ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Shape.white)
    }
}

extension CallScreen {
    /// how far the centred name and picture move up to clear the buttons; none where the screen has the room, and
    /// never past `top`, the bottom of the fold button's row
    static func identityLift(screen: CGFloat, identity: CGFloat, controls: CGFloat, top: CGFloat) -> CGFloat {
        guard screen > 0 else { return 0 }
        let identityBottom = (screen + identity) / 2
        let controlsTop = screen - controls - SharedStyle.Space.x20
        let room = (screen - identity) / 2 - top
        return max(0, min(identityBottom - controlsTop + SharedStyle.Space.x16, room))
    }

    /// the corners keep clear of the safe area, and of the bars and the buttons while they show: from their heights
    /// alone, which a show or hide moving them leaves as they are
    static func tileInsets(safeArea: EdgeInsets, topBar: CGFloat, controls: CGFloat) -> EdgeInsets {
        let bottom = controls > 0 ? max(controls + SharedStyle.Space.x20, safeArea.bottom) : safeArea.bottom
        return EdgeInsets(
            top: safeArea.top + topBar + SharedStyle.Space.x12,
            leading: safeArea.leading + SharedStyle.Space.x16,
            bottom: bottom + SharedStyle.Space.x12,
            trailing: safeArea.trailing + SharedStyle.Space.x16
        )
    }
}

/// The peer's picture in a circle, or their letter on their colour; the call's screen and the system's picture in
/// picture show it.
struct CallPeerPicture: View {
    let avatars: AvatarService
    let peer: BareJID
    let account: BareJID
    let name: String
    let size: CGFloat
    @ObservedObject private var slot: AvatarSlot

    init(avatars: AvatarService, peer: BareJID, account: BareJID, name: String, size: CGFloat) {
        self.avatars = avatars
        self.peer = peer
        self.account = account
        self.name = name
        self.size = size
        _slot = ObservedObject(wrappedValue: avatars.slot(for: peer, account: account))
    }

    var body: some View {
        Group {
            if let picture = avatars.image(for: peer, account: account) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                SharedLetterAvatarView(jid: peer, size: size, letterSource: name)
            }
        }
        .accessibilityHidden(true)
        .task(id: peer) {
            await avatars.watch(peer, account: account)
        }
    }
}
