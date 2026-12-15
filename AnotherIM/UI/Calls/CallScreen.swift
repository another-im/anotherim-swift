import SwiftUI
import UIKit

/// A one-to-one call over the whole window. A voice call: the peer's picture and name on their colour (or a colour
/// taken from their picture), the state or the time, the security line with the seven emoji; a video call: their
/// camera filling the screen and ours in a small window that a finger moves to any corner and a tap swaps with it,
/// the bars hidden by a tap on the video. Under it the round buttons with their words: Speaker, Mute, Video, Flip and
/// End; Decline and Answer while it rings; Retry and Close once it is over. Over it, top leading, the button that
/// folds the call into the bar over the app. A notice from the calls slides in at the top.
struct CallScreen: View {
    private static let space = "call"

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var avatars: AvatarService
    @ObservedObject var calls: CallsModel
    let call: ActiveCall

    @State private var controlsVisible = true
    @State private var localFullscreen = false
    @State private var photoBackground: SharedStyle.Avatar.PhotoBackground?
    @State private var screenHeight: CGFloat = 0
    @State private var safeArea = EdgeInsets()
    @State private var topBarBottom: CGFloat = 0
    @State private var controlsTop: CGFloat = 0
    @State private var controlsHeight: CGFloat = 0
    @State private var identityHeight: CGFloat = 0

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
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY } action: { topBarBottom = $0 }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                if chromeVisible {
                    controls
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                            controlsTop = $0.minY
                            controlsHeight = $0.height
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, SharedStyle.Space.x24)
            .padding(.top, safeArea.top)
            .padding(.bottom, SharedStyle.Space.x20)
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
        .coordinateSpace(.named(Self.space))
        .contentShape(Rectangle())
        .task(id: call.id) {
            await avatars.request(call.peer, account: call.account)
        }
        .task(id: pictureID) {
            photoBackground = picture.flatMap { SharedStyle.Avatar.photoBackground(for: $0) }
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

    /// the peer's camera is there and sends; a paused one shows its picture, not its last frame frozen
    var remoteVideoReady: Bool {
        call.isRemoteVideoAvailable && call.state == .connected && !call.isPeerVideoPaused
    }

    /// a camera fills the screen: the bars go white over it and hide by a tap
    var liveVideo: Bool {
        guard call.isVideo else { return false }
        return localFullscreen ? call.isLocalVideoAvailable && call.isVideoEnabled : remoteVideoReady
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

    /// the fold button and, over a live camera, the name, the time and the security line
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
            securityLine(onVideo: true)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(SharedStyle.Colors.Shape.white)
    }

    /// two thirds of the picture on a short phone, where the name and the buttons need the room
    func pictureSize(_ size: CGFloat) -> CGFloat {
        screenHeight > 0 && screenHeight < CallMetrics.shortScreen ? (size * 2 / 3).rounded() : size
    }

    /// how far the centred name and picture move up to clear the buttons; none where the screen has the room
    var identityLift: CGFloat {
        guard screenHeight > 0 else { return 0 }
        let identityBottom = (screenHeight + identityHeight) / 2
        let controlsTop = screenHeight - controlsHeight - SharedStyle.Space.x20
        return max(0, identityBottom - controlsTop + SharedStyle.Space.x16)
    }

    func identity(size: CGFloat) -> some View {
        VStack(spacing: SharedStyle.Space.x24) {
            peerPicture(size: size)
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
            securityLine(onVideo: false)
        }
        .padding(.horizontal, SharedStyle.Space.x32)
        .foregroundStyle(SharedStyle.Colors.Text.main)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { identityHeight = $0 }
        .offset(y: -identityLift)
    }

    @ViewBuilder
    func peerPicture(size: CGFloat) -> some View {
        if let picture {
            Image(uiImage: picture)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .accessibilityHidden(true)
        } else {
            SharedLetterAvatarView(jid: call.peer, size: size, letterSource: call.name)
                .accessibilityHidden(true)
        }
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

    /// how the peer's DTLS fingerprint reached us, and the seven emoji both ends derive from the two fingerprints:
    /// read aloud and compared, they catch a fingerprint swapped on the way whatever the seal (`calls Security`)
    @ViewBuilder
    func securityLine(onVideo: Bool) -> some View {
        if call.isLive, !call.sas.isEmpty || call.encryption == "omemo" {
            let tint = onVideo ? SharedStyle.Colors.Shape.white : SharedStyle.Colors.Text.main
            VStack(spacing: SharedStyle.Space.x8) {
                if call.encryption == "omemo" {
                    Label(verdictText, systemImage: "lock.fill")
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(tint.opacity(0.72))
                        .multilineTextAlignment(.center)
                }
                if !call.sas.isEmpty {
                    HStack(spacing: SharedStyle.Space.x12) {
                        ForEach(Array(call.sas.enumerated()), id: \.offset) { _, entry in
                            VStack(spacing: SharedStyle.Space.x2) {
                                Text(entry.emoji)
                                    .font(SharedStyle.Fonts.title2)
                                Text(entry.name)
                                    .font(SharedStyle.Fonts.caption2)
                                    .foregroundStyle(tint.opacity(0.6))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "Call.security.sasAccessibility", defaultValue: "Security emoji: \(call.sasNames.joined(separator: ", "))"))
                    Text(String(localized: "Call.security.compare", defaultValue: "Compare these with \(call.name). If they differ, someone is between you"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(tint.opacity(0.6))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, SharedStyle.Space.x12)
        }
    }

    var verdictText: String {
        switch call.trust {
        case "trusted": String(localized: "Call.security.trusted", defaultValue: "Verified with a trusted OMEMO key")
        case "undecided": String(localized: "Call.security.undecided", defaultValue: "Encrypted; the OMEMO key is not verified yet")
        default: String(localized: "Call.security.untrusted", defaultValue: "Encrypted; the OMEMO key is \(call.trust.isEmpty ? "of unknown trust" : call.trust)")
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
            fullscreenVideo
                .ignoresSafeArea()
            if hasPictureInPicture {
                CallVideoTile(insets: tileInsets, swap: swapVideos) {
                    pictureInPicture
                }
            }
        }
    }

    func swapVideos() {
        withAnimation(SharedStyle.Motion.bar) { localFullscreen.toggle() }
    }

    /// the corners keep clear of the safe area, and of the bars and the buttons while they show
    var tileInsets: EdgeInsets {
        let top = chromeVisible ? max(topBarBottom, safeArea.top) : safeArea.top
        let bottom = chromeVisible && controlsTop > 0 ? max(screenHeight - controlsTop, safeArea.bottom) : safeArea.bottom
        return EdgeInsets(
            top: top + SharedStyle.Space.x12,
            leading: safeArea.leading + SharedStyle.Space.x16,
            bottom: bottom + SharedStyle.Space.x12,
            trailing: safeArea.trailing + SharedStyle.Space.x16
        )
    }

    @ViewBuilder
    var fullscreenVideo: some View {
        if localFullscreen {
            localVideo
        } else if remoteVideoReady {
            WebRTCRenderView(registry: calls.rendererRegistry, kind: .remote, mirrored: false)
        } else {
            ground.overlay { identity(size: pictureSize(CallMetrics.videoPicture)) }
        }
    }

    @ViewBuilder
    var pictureInPicture: some View {
        if localFullscreen, remoteVideoReady {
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
        localFullscreen ? remoteVideoReady : call.isLocalVideoAvailable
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
