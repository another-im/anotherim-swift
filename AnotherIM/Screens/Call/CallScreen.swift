import SwiftUI
import UIKit

struct CallScreen: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject var calls: CallsModel
    let call: Call

    @State private var controlsVisible = true
    @State private var localFullscreen = false

    var body: some View {
        ZStack {
            if call.isVideo {
                videoSurface
            } else {
                audioSurface
            }

            VStack(spacing: 0) {
                header
                Spacer()
                if controlsVisible || !call.isVideo || call.isEndingOrFinished {
                    controls
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .background(SharedStyle.Colors.Background.dark)
        .foregroundStyle(.white)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            guard call.isVideo, !call.isEndingOrFinished else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                controlsVisible.toggle()
            }
        }
    }
}

private extension CallScreen {
    var header: some View {
        VStack(spacing: 6) {
            Text(call.name)
                .font(.title2.weight(.semibold))
                .lineLimit(1)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(status(at: context.date))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
        .padding(.top, 46)
        .frame(maxWidth: .infinity)
    }

    var audioSurface: some View {
        ZStack {
            LinearGradient(
                colors: [Color.black, Color.indigo.opacity(0.7), Color.black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                avatar(size: 156)
                    .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
                peerTitle
                    .font(.largeTitle.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 36)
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
        } else if call.isRemoteVideoAvailable {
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
            if localFullscreen, call.isRemoteVideoAvailable {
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
        .background(Color.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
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
            Color.black.opacity(0.8)
                .overlay {
                    Image(systemName: "video.slash.fill")
                        .font(.title)
                        .foregroundStyle(.white.opacity(0.65))
                }
        }
    }

    var videoPlaceholder: some View {
        LinearGradient(
            colors: [Color.black, Color.indigo.opacity(0.5), Color.black],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay {
            avatar(size: 128)
        }
    }

    var hasPictureInPicture: Bool {
        localFullscreen ? call.isRemoteVideoAvailable : call.isLocalVideoAvailable
    }

    @ViewBuilder
    var controls: some View {
        if case .finished(let reason) = call.phase {
            terminalControls(reason)
        } else {
            VStack(spacing: 22) {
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
                        control(
                            icon: "camera.rotate.fill",
                            title: String(localized: .callActionFlip),
                            selected: false,
                            action: calls.switchCamera
                        )
                    }
                }

                Button(action: calls.requestEnd) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .frame(width: 74, height: 74)
                        .background(Color.red)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(.callActionEnd)
            }
            .padding(.bottom, 34)
        }
    }

    func terminalControls(_ reason: Call.FinishReason) -> some View {
        VStack(spacing: 18) {
            Text(finishText(reason))
                .font(.headline)
                .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                if reason == .permissionDenied {
                    Button(.callActionSettings) {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        openURL(url)
                    }
                    .buttonStyle(.borderedProminent)
                } else if call.direction == .outgoing, reason.permitsRetry {
                    Button(.callActionRetry, action: calls.retry)
                        .buttonStyle(.borderedProminent)
                }

                Button(.callActionClose, action: calls.closeFinished)
                    .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 52)
    }

    func control(icon: String, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 58, height: 58)
                    .background(selected ? Color.white : Color.white.opacity(0.16))
                    .foregroundStyle(selected ? Color.black : Color.white)
                    .clipShape(Circle())
                Text(title)
                    .font(.caption)
            }
        }
        .buttonStyle(.plain)
    }

    func avatar(size: CGFloat) -> some View {
        Circle()
            .fill(.white.opacity(0.14))
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.3, weight: .semibold))
            }
    }

    var initials: String {
        let words = call.name.split(separator: " ").prefix(2)
        let value = words.compactMap(\.first).map(String.init).joined()
        return value.isEmpty ? String(call.peer.rawValue.prefix(2)).uppercased() : value.uppercased()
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
