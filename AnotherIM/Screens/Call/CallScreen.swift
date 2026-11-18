import SwiftUI
import UIKit

struct CallScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var avatars: AvatarService
    @ObservedObject var calls: CallsModel
    let call: ActiveCall

    @State private var controlsVisible = true
    @State private var localFullscreen = false
    @State private var photoBackground: SharedStyle.Avatar.PhotoBackground?
    @State private var screenHeight: CGFloat = 0
    @State private var controlsHeight: CGFloat = 0
    @State private var identityHeight: CGFloat = 0

    var body: some View {
        ZStack {
            if call.isVideo {
                videoSurface
            } else {
                audioSurface
            }

            VStack(spacing: 0) {
                if liveVideoSurface {
                    videoHeader
                }
                Spacer()
                if controlsVisible || !call.isVideo || call.isEndingOrFinished {
                    controls
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.size.height
                        } action: { height in
                            controlsHeight = height
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, SharedStyle.Space.x24)
            .padding(.vertical, SharedStyle.Space.x20)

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
        .background(callBackground)
        .ignoresSafeArea()
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { height in
            screenHeight = height
        }
        .contentShape(Rectangle())
        .task(id: call.id) {
            await avatars.request(call.peer, account: call.account)
        }
        .task(id: avatarImageID) {
            photoBackground = avatarImage.flatMap {
                SharedStyle.Avatar.photoBackground(for: $0)
            }
        }
        .onTapGesture {
            guard liveVideoSurface, !call.isEndingOrFinished else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                controlsVisible.toggle()
            }
        }
    }
}

private extension CallScreen {
    var callStyle: SharedStyle.Avatar.Style {
        SharedStyle.Avatar.style(for: call.peer.rawValue)
    }

    var avatarImage: UIImage? {
        avatars.image(for: call.peer, account: call.account)
    }

    var avatarImageID: ObjectIdentifier? {
        guard let image = avatarImage else { return nil }
        return ObjectIdentifier(image)
    }

    var callBackground: Color {
        photoBackground?.color(for: colorScheme) ?? callStyle.callBackground
    }

    var remoteVideoReady: Bool {
        call.isRemoteVideoAvailable && call.state == .connected
    }

    var liveVideoSurface: Bool {
        guard call.isVideo else { return false }
        return localFullscreen ? call.isLocalVideoAvailable && call.isVideoEnabled : remoteVideoReady
    }

    var slotSurface: Bool {
        !liveVideoSurface
    }

    var videoHeader: some View {
        VStack(spacing: SharedStyle.Space.x6) {
            Text(call.name)
                .font(SharedStyle.Fonts.title2.weight(.semibold))
                .lineLimit(1)

            statusLabel
                .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))

            securityLine(onVideo: true)
        }
        .padding(.top, SharedStyle.Space.x48)
        .frame(maxWidth: .infinity)
        .foregroundStyle(SharedStyle.Colors.Shape.white)
    }

    var audioSurface: some View {
        callBackground
            .ignoresSafeArea()
            .overlay {
                identity(size: avatarSize(156))
            }
    }

    /// The avatar's size on a tall screen, two thirds of it on a short one
    /// (a 4" or 4.7" phone), where the name and the controls need the room.
    func avatarSize(_ size: CGFloat) -> CGFloat {
        screenHeight > 0 && screenHeight < 700 ? (size * 2 / 3).rounded() : size
    }

    /// How far the centred name and avatar move up to clear the controls;
    /// none where the screen has the room.
    var identityLift: CGFloat {
        guard screenHeight > 0 else { return 0 }
        let identityBottom = (screenHeight + identityHeight) / 2
        let controlsTop = screenHeight - controlsHeight - 18
        return max(0, identityBottom - controlsTop + SharedStyle.Space.x16)
    }

    func identity(size: CGFloat) -> some View {
        VStack(spacing: SharedStyle.Space.x24) {
            avatar(size: size)

            VStack(spacing: SharedStyle.Space.x6) {
                peerTitle
                    .font(SharedStyle.Fonts.largeTitle.weight(.semibold))
                    .multilineTextAlignment(.center)

                statusLabel
                    .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.62))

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
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { height in
            identityHeight = height
        }
        .offset(y: -identityLift)
    }

    @ViewBuilder
    func avatar(size: CGFloat) -> some View {
        if let image = avatarImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            SharedLetterAvatarView(
                jid: call.peer,
                size: size,
                letterSource: call.name
            )
        }
    }

    @ViewBuilder
    var peerTitle: some View {
        if call.name == call.peer.rawValue, let localpart = call.peer.localpart {
            VStack(spacing: 0) {
                Text(localpart)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("@\(call.peer.domain)")
            }
        } else {
            Text(call.name)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    var statusLabel: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(status(at: context.date))
                .font(SharedStyle.Fonts.subheadline.monospacedDigit())
        }
    }

    /// The verdict and the short authentication string (`calls Security`):
    /// how the peer's DTLS fingerprint reached us, and the seven emoji both
    /// ends derive from the two fingerprints -- read aloud and compared,
    /// they catch a fingerprint swapped on the way whatever the seal.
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
                    .accessibilityLabel(String(
                        localized: "Call.security.sasAccessibility",
                        defaultValue: "Security emoji: \(call.sasNames.joined(separator: ", "))"
                    ))
                    Text(String(
                        localized: "Call.security.compare",
                        defaultValue: "Compare these with \(call.name). If they differ, someone is between you."
                    ))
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
        case "trusted":
            String(localized: "Call.security.trusted", defaultValue: "Verified with a trusted OMEMO key")

        case "undecided":
            String(localized: "Call.security.undecided", defaultValue: "Encrypted; the OMEMO key is not verified yet")

        default:
            String(localized: "Call.security.untrusted", defaultValue: "Encrypted; the OMEMO key is \(call.trust.isEmpty ? "of unknown trust" : call.trust)")
        }
    }

    func noticeBanner(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Shape.white)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x12)
            .background(SharedStyle.Colors.Shape.black.opacity(0.6))
            .clipShape(Capsule())
            .onTapGesture {
                calls.dismissNotice()
            }
    }

    var videoSurface: some View {
        ZStack(alignment: .topTrailing) {
            fullscreenVideo
                .ignoresSafeArea()

            if hasPictureInPicture {
                pictureInPicture
                    .padding(.top, 112)
                    .padding(.trailing, SharedStyle.Space.x16)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                            localFullscreen.toggle()
                        }
                    }
            }
        }
    }

    @ViewBuilder
    var fullscreenVideo: some View {
        if localFullscreen {
            localVideo
        } else if remoteVideoReady {
            WebRTCRenderView(
                registry: calls.rendererRegistry,
                kind: .remote,
                mirrored: false
            )
        } else {
            videoPlaceholder
        }
    }

    var pictureInPicture: some View {
        Group {
            if localFullscreen, remoteVideoReady {
                WebRTCRenderView(
                    registry: calls.rendererRegistry,
                    kind: .remote,
                    mirrored: false
                )
            } else {
                localVideo
            }
        }
        .frame(width: 112, height: 164)
        .background(SharedStyle.Colors.Shape.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(SharedStyle.Colors.Shape.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: SharedStyle.Colors.Shape.black.opacity(0.4), radius: 18, y: 8)
    }

    @ViewBuilder
    var localVideo: some View {
        if call.isLocalVideoAvailable, call.isVideoEnabled {
            WebRTCRenderView(
                registry: calls.rendererRegistry,
                kind: .local,
                mirrored: true
            )
        } else {
            SharedStyle.Colors.Shape.black.opacity(0.8)
                .overlay {
                    Image(systemName: "video.slash.fill")
                        .font(SharedStyle.Fonts.title)
                        .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.65))
                }
        }
    }

    var videoPlaceholder: some View {
        callBackground
            .overlay {
                identity(size: avatarSize(128))
            }
    }

    var hasPictureInPicture: Bool {
        localFullscreen ? remoteVideoReady : call.isLocalVideoAvailable
    }

    @ViewBuilder
    var controls: some View {
        if call.isEndingOrFinished {
            terminalControls
        } else if call.isIncomingRinging {
            incomingControls
        } else {
            activeControls
        }
    }

    var incomingControls: some View {
        VStack(spacing: SharedStyle.Space.x24) {
            secondaryControls(includeFlip: false)

            HStack(spacing: SharedStyle.Space.x32) {
                Button {
                    calls.reject(sid: call.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 24, weight: .medium))
                        .frame(width: 74, height: 74)
                        .background(SharedStyle.Colors.Status.red.opacity(0.14))
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(.callActionDecline)

                Button {
                    calls.accept(sid: call.id)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 24, weight: .medium))
                        .frame(width: 74, height: 74)
                        .background(callStyle.ink)
                        .foregroundStyle(callStyle.fill)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(.callActionAnswer)
            }
        }
        .padding(.bottom, SharedStyle.Space.x32)
    }

    var activeControls: some View {
        VStack(spacing: SharedStyle.Space.x24) {
            secondaryControls(includeFlip: true)

            Button(action: calls.hangUp) {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .frame(width: 74, height: 74)
                    .background(endButtonBackground)
                    .foregroundStyle(endButtonForeground)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(.callActionEnd)
        }
        .padding(.bottom, SharedStyle.Space.x32)
    }

    /// Four 58 pt buttons 24 pt apart are wider than a 320 pt screen: there
    /// they close up.
    func secondaryControls(includeFlip: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            secondaryControlsRow(includeFlip: includeFlip, spacing: SharedStyle.Space.x24)
            secondaryControlsRow(includeFlip: includeFlip, spacing: SharedStyle.Space.x8)
        }
    }

    func secondaryControlsRow(includeFlip: Bool, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            control(
                icon: call.isSpeakerEnabled ? "speaker.wave.3.fill" : "speaker.wave.2.fill",
                title: String(localized: .callActionSpeaker),
                selected: call.isSpeakerEnabled,
                action: calls.toggleSpeaker
            )
            control(
                icon: call.isMuted ? "mic.slash.fill" : "mic.fill",
                title: String(localized: .callActionMute),
                selected: call.isMuted,
                action: calls.toggleMute
            )
            if call.isVideo {
                control(
                    icon: call.isVideoEnabled ? "video.fill" : "video.slash.fill",
                    title: String(localized: .callActionVideo),
                    selected: call.isVideoEnabled,
                    action: calls.toggleVideo
                )
                if includeFlip {
                    control(
                        icon: "camera.rotate.fill",
                        title: String(localized: .callActionFlip),
                        selected: false,
                        action: calls.switchCamera
                    )
                }
            }
        }
    }

    var terminalControls: some View {
        VStack(spacing: SharedStyle.Space.x20) {
            Text(finishText)
                .font(SharedStyle.Fonts.headline)
                .multilineTextAlignment(.center)

            if call.state == .failed, !call.endReason.isEmpty {
                Text(call.endReason)
                    .font(SharedStyle.Fonts.footnote)
                    .opacity(0.7)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: SharedStyle.Space.x32) {
                if call.direction == .outgoing, call.outcome != .ended {
                    terminalActionButton(
                        icon: "arrow.clockwise",
                        title: String(localized: .callActionRetry),
                        prominent: true,
                        action: calls.retry
                    )
                }

                terminalActionButton(
                    icon: "xmark",
                    title: String(localized: .callActionClose),
                    prominent: false,
                    action: calls.closeFinished
                )
            }
        }
        .padding(.horizontal, SharedStyle.Space.x20)
        .padding(.bottom, SharedStyle.Space.x48)
        .foregroundStyle(slotSurface ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Shape.white)
    }

    func terminalActionButton(
        icon: String,
        title: String,
        prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .medium))
                .frame(width: 74, height: 74)
                .background(terminalActionBackground(prominent: prominent))
                .foregroundStyle(terminalActionForeground(prominent: prominent))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    func terminalActionBackground(prominent: Bool) -> Color {
        if prominent {
            return slotSurface ? callStyle.ink : SharedStyle.Colors.Shape.white
        }
        return SharedStyle.Colors.Shape.white.opacity(0.16)
    }

    func terminalActionForeground(prominent: Bool) -> Color {
        if prominent {
            return slotSurface ? callStyle.fill : SharedStyle.Colors.Shape.black
        }
        return slotSurface ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Shape.white
    }

    func control(icon: String, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 58, height: 58)
                .background(controlBackground(selected: selected))
                .foregroundStyle(controlForeground(selected: selected))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    func controlBackground(selected: Bool) -> Color {
        guard !slotSurface else {
            return SharedStyle.Colors.Shape.white.opacity(0.16)
        }
        return selected ? SharedStyle.Colors.Shape.white : SharedStyle.Colors.Shape.white.opacity(0.16)
    }

    func controlForeground(selected: Bool) -> Color {
        guard !slotSurface else {
            return SharedStyle.Colors.Text.main.opacity(selected ? 0.9 : 0.55)
        }
        return selected ? SharedStyle.Colors.Shape.black : SharedStyle.Colors.Shape.white
    }

    var endButtonBackground: Color {
        slotSurface ? SharedStyle.Colors.Status.red.opacity(0.14) : SharedStyle.Colors.Status.red
    }

    var endButtonForeground: Color {
        slotSurface ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Shape.white
    }

    func status(at date: Date) -> String {
        switch call.state {
        case .calling:
            String(localized: .callStatusCalling)

        case .ringing:
            String(localized: .callStatusRinging)

        case .incoming:
            String(localized: .callStatusIncoming)

        case .connecting:
            String(localized: .callStatusConnecting)

        case .connected:
            duration(from: call.connectedAt, to: date)

        case .ended, .failed:
            finishText
        }
    }

    func duration(from start: Date?, to end: Date) -> String {
        guard let start else { return String(localized: .callStatusActive) }
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// The end in the app's words, from the backend's outcome.
    var finishText: String {
        if call.state == .failed {
            return call.endReason.localizedCaseInsensitiveContains("media path")
                ? String(localized: .callFinishConnectivity)
                : String(localized: .callFinishApplication)
        }
        switch call.outcome ?? .ended {
        case .ended: return String(localized: .callFinishEnded)
        case .declined: return String(localized: .callFinishDeclined)
        case .unanswered: return String(localized: .callFinishTimeout)
        case .missed: return String(localized: .callFinishCancelled)
        case .otherDevice: return String(localized: .callFinishAnsweredElsewhere)
        case .failed: return String(localized: .callFinishApplication)
        case .unknown: return String(localized: .callFinishEnded)
        }
    }
}
