import SwiftUI
import UIKit

struct CallScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var avatars: AvatarService
    @ObservedObject var calls: CallsModel
    let call: Call

    @State private var controlsVisible = true
    @State private var localFullscreen = false
    @State private var photoBackground: SharedStyle.Avatar.PhotoBackground?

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
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .background(callBackground)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .task(id: call.id) {
            await avatars.request(call.peer, account: call.owner)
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
        avatars.image(for: call.peer, account: call.owner)
    }

    var avatarImageID: ObjectIdentifier? {
        guard let image = avatarImage else { return nil }
        return ObjectIdentifier(image)
    }

    var callBackground: Color {
        photoBackground?.color(for: colorScheme) ?? callStyle.callBackground
    }

    var remoteVideoReady: Bool {
        call.isRemoteVideoAvailable && call.mediaState == .connected
    }

    var liveVideoSurface: Bool {
        guard call.isVideo else { return false }
        return localFullscreen ? call.isLocalVideoAvailable && call.isVideoEnabled : remoteVideoReady
    }

    var slotSurface: Bool {
        !liveVideoSurface
    }

    var videoHeader: some View {
        VStack(spacing: 6) {
            Text(call.name)
                .font(.title2.weight(.semibold))
                .lineLimit(1)

            statusLabel
                .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))
        }
        .padding(.top, 46)
        .frame(maxWidth: .infinity)
        .foregroundStyle(SharedStyle.Colors.Shape.white)
    }

    var audioSurface: some View {
        callBackground
            .ignoresSafeArea()
            .overlay {
                identity(size: 156)
            }
    }

    func identity(size: CGFloat) -> some View {
        VStack(spacing: 24) {
            avatar(size: size)

            VStack(spacing: 6) {
                peerTitle
                    .font(.largeTitle.weight(.semibold))
                    .multilineTextAlignment(.center)

                statusLabel
                    .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.62))
            }
        }
        .padding(.horizontal, 36)
        .foregroundStyle(SharedStyle.Colors.Text.main)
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
                .font(.subheadline.monospacedDigit())
        }
    }

    var videoSurface: some View {
        ZStack(alignment: .topTrailing) {
            fullscreenVideo
                .ignoresSafeArea()

            if hasPictureInPicture {
                pictureInPicture
                    .padding(.top, 112)
                    .padding(.trailing, 16)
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
                        .font(.title)
                        .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.65))
                }
        }
    }

    var videoPlaceholder: some View {
        callBackground
            .overlay {
                identity(size: 128)
            }
    }

    var hasPictureInPicture: Bool {
        localFullscreen ? remoteVideoReady : call.isLocalVideoAvailable
    }

    @ViewBuilder
    var controls: some View {
        if case .finished(let reason) = call.phase {
            terminalControls(reason)
        } else if call.isIncomingRinging {
            incomingControls
        } else {
            activeControls
        }
    }

    var incomingControls: some View {
        VStack(spacing: 22) {
            secondaryControls(includeFlip: false)

            HStack(spacing: 28) {
                Button(action: calls.requestEnd) {
                    Image(systemName: "xmark")
                        .font(.system(size: 24, weight: .medium))
                        .frame(width: 74, height: 74)
                        .background(SharedStyle.Colors.Status.red.opacity(0.14))
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(.callActionDecline)

                Button(action: calls.requestAnswer) {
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
        .padding(.bottom, 34)
    }

    var activeControls: some View {
        VStack(spacing: 22) {
            secondaryControls(includeFlip: true)

            Button(action: calls.requestEnd) {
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
        .padding(.bottom, 34)
    }

    func secondaryControls(includeFlip: Bool) -> some View {
        HStack(spacing: 24) {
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

    func terminalControls(_ reason: Call.FinishReason) -> some View {
        VStack(spacing: 18) {
            Text(finishText(reason))
                .font(.headline)
                .multilineTextAlignment(.center)

            HStack(spacing: 28) {
                if reason == .permissionDenied {
                    Button(.callActionSettings) {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        openURL(url)
                    }
                    .buttonStyle(.borderedProminent)
                } else if call.direction == .outgoing, reason.permitsRetry {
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
        .padding(.horizontal, 20)
        .padding(.bottom, 52)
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
        switch call.phase {
        case .preparing:
            String(localized: .callStatusPreparing)

        case .calling:
            String(localized: .callStatusCalling)

        case .ringing:
            if call.direction == .incoming {
                String(localized: .callStatusIncoming)
            } else {
                String(localized: .callStatusRinging)
            }

        case .connecting:
            String(localized: .callStatusConnecting)

        case .connected:
            duration(from: call.connectedAt, to: date)

        case .reconnecting:
            String(localized: .callStatusReconnecting)

        case .ending:
            String(localized: .callStatusEnding)

        case .finished(let reason):
            finishText(reason)
        }
    }

    func duration(from start: Date?, to end: Date) -> String {
        guard let start else { return String(localized: .callStatusActive) }
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func finishText(_ reason: Call.FinishReason) -> String {
        switch reason {
        case .ended: String(localized: .callFinishEnded)
        case .busy: String(localized: .callFinishBusy)
        case .declined: String(localized: .callFinishDeclined)
        case .cancelled: String(localized: .callFinishCancelled)
        case .timeout: String(localized: .callFinishTimeout)
        case .unsupported: String(localized: .callFinishUnsupported)
        case .connectivityError: String(localized: .callFinishConnectivity)
        case .applicationError: String(localized: .callFinishApplication)
        case .identityUntrusted: String(localized: .callFinishIdentityUntrusted)
        case .permissionDenied: String(localized: .callFinishPermission)
        case .callKitFailed: String(localized: .callFinishCallkit)
        case .accountUnavailable: String(localized: .callFinishAccount)
        case .answeredElsewhere: String(localized: .callFinishAnsweredElsewhere)
        }
    }
}
