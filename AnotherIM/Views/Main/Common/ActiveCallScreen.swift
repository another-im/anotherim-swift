import another_xmpp_swift
import Combine
import SwiftUI

struct ActiveCallScreen: View {
    let call: Call

    var body: some View {
        Group {
            if call.media == .video {
                VideoCallView(call: call)
            } else {
                AudioCallView(call: call)
            }
        }
        .gradientBackground()
    }
}

private struct AudioCallView: View {
    let call: Call
    @StateObject private var duration = CallDuration()

    var body: some View {
        VStack {
            Spacer()
            CallUserView(
                username: call.name,
                title: shouldShowDuration(call) ? duration.formattedDuration(for: call) : callLabel(call),
                isAnimating: call.status != .finished
            )

            Spacer()
            CallActionsView(call: call)
        }
        .frame(maxWidth: .infinity)
        .ignoresSafeArea()
        .gradientBackground()
        .onAppear {
            duration.setRunning(call.status == .connected)
        }
        .onChange(of: call.status) { _, newValue in
            duration.setRunning(newValue == .connected)
        }
    }
}

private struct VideoCallView: View {
    private enum FullscreenRenderer: Equatable {
        case local
        case remote
    }

    let call: Call
    @StateObject private var duration = CallDuration()

    @State private var localVideo = makeLocal()
    @State private var remoteVideo = makeRemote()

    @State private var isLocalVideoAvailable = false
    @State private var isRemoteVideoAvailable = false

    @State private var fullscreened: FullscreenRenderer = .local
    @State private var isControlsVisible = true

    let pipSize = CGSize(width: 120, height: 180)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            localVideo
                .ignoresSafeArea()
                .frame(
                    width: fullscreened == .remote ? pipSize.width : nil,
                    height: fullscreened == .remote ? pipSize.height : nil
                )
                .clipShape(
                    fullscreened == .remote
                        ? AnyShape(RoundedRectangle(cornerRadius: 12))
                        : AnyShape(Rectangle())
                )
                .opacity(isLocalVideoAvailable ? 1 : 0)
                .padding(fullscreened == .remote ? 16 : 0)
                .contentShape(fullscreened == .remote ? RoundedRectangle(cornerRadius: 12) : RoundedRectangle(cornerRadius: 1))
                .onTapGesture {
                    doTap(isOnLocal: true)
                }
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: fullscreened == .remote ? .topTrailing : .center
                )
                .zIndex(fullscreened == .remote ? 3 : 2)

            remoteVideo
                .ignoresSafeArea()
                .frame(
                    width: fullscreened == .remote ? nil : pipSize.width,
                    height: fullscreened == .remote ? nil : pipSize.height
                )
                .clipShape(
                    fullscreened == .remote
                        ? AnyShape(Rectangle())
                        : AnyShape(RoundedRectangle(cornerRadius: 12))
                )
                .opacity(isRemoteVideoAvailable ? 1 : 0)
                .allowsHitTesting(isRemoteVideoAvailable)
                .padding(fullscreened == .remote ? 0 : 16)
                .contentShape(fullscreened == .remote ? RoundedRectangle(cornerRadius: 1) : RoundedRectangle(cornerRadius: 12))
                .onTapGesture {
                    doTap(isOnLocal: false)
                }
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: fullscreened == .remote ? .center : .topTrailing
                )
                .zIndex(fullscreened == .remote ? 2 : 3)

            if isControlsVisible {
                VStack(spacing: 4) {
                    Text(call.name)
                        .font(.head2semibold)
                        .foregroundStyle(.white)

                    Text(shouldShowDuration(call) ? duration.formattedDuration(for: call) : callLabel(call))
                        .font(.body2)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.top, 24)
                .frame(maxWidth: .infinity, alignment: .top)
                .zIndex(10)

                CallActionsView(call: call)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(10)
            }
        }
        .background(.black)
        .task {
            for await state in await appStore.stateStream() {
                guard let activeCall = state.callState.activeCall else { continue }
                guard activeCall.session == call.session else { continue }

                if isLocalVideoAvailable != activeCall.isLocalVideoAvailable {
                    isLocalVideoAvailable = activeCall.isLocalVideoAvailable
                    if activeCall.isLocalVideoAvailable {
                        await appStore.send(.call(.video(.attachLocalRenderer)))
                    }
                }

                if isRemoteVideoAvailable != activeCall.isRemoteVideoAvailable {
                    isRemoteVideoAvailable = activeCall.isRemoteVideoAvailable
                    if activeCall.isRemoteVideoAvailable {
                        await appStore.send(.call(.video(.attachRemoteRenderer)))
                    }
                }
            }
        }
        .onAppear {
            duration.setRunning(call.status == .connected)
        }
        .onChange(of: call.status) { _, newValue in
            duration.setRunning(newValue == .connected)
        }
        .onChange(of: isRemoteVideoAvailable) { oldValue, newValue in
            if oldValue == false, newValue == true {
                fullscreened = .remote
                isControlsVisible = false
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isControlsVisible)
        .animation(.easeInOut(duration: 0.2), value: fullscreened)
    }

    private func doTap(isOnLocal: Bool) {
        let tappedOn: FullscreenRenderer = isOnLocal ? .local : .remote
        if fullscreened == tappedOn {
            isControlsVisible.toggle()
        } else {
            fullscreened = tappedOn
        }
    }

    private static func makeLocal() -> RTCMTLRendererView {
        RTCMTLRendererView(kind: .local, isMirrored: true)
    }

    private static func makeRemote() -> RTCMTLRendererView {
        RTCMTLRendererView(kind: .remote, isMirrored: false)
    }
}

struct CallUserView: View {
    let username: String
    let title: String
    let isAnimating: Bool

    @State private var animate = false

    var body: some View {
        VStack(spacing: 32) {
            SharedAvatarView(
                iconType: .charCircle(username),
                iconSize: .large
            )
            .overlay {
                ZStack {
                    Circle()
                        .stroke(Color.Material.Text.main.opacity(0.3), lineWidth: 2)
                        .scaleEffect(animate ? 1.4 : 1.0)
                        .opacity(animate ? 0 : 0.6)

                    Circle()
                        .stroke(Color.Material.Text.main.opacity(0.3), lineWidth: 2)
                        .scaleEffect(animate ? 1.2 : 1.0)
                        .opacity(animate ? 0 : 0.6)
                }
                .animation(
                    .easeInOut(duration: 1.5)
                        .repeatForever(autoreverses: false),
                    value: animate
                )
            }

            VStack(spacing: UIConstants.mediumSpacing) {
                Text(username)
                    .font(.head2semibold)
                    .foregroundStyle(Color.Material.Text.main)

                Text(title)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)
            }
        }
        .onAppear {
            animate = isAnimating
        }
        .onChange(of: isAnimating) { _, newValue in
            animate = newValue
        }
    }
}

private func callLabel(_ call: Call) -> String {
    switch call.status {
    case .preparing, .prepared, .reported, .connecting, .ending:
        L10n.Call.Status.connecting

    case .ringing:
        L10n.Call.Status.ringing

    case .connected:
        L10n.Call.Status.active

    case .finished:
        switch call.finishReason {
        case .ended, .retracted, .acceptedElsewhere:
            L10n.Call.Status.finished

        case .busy:
            L10n.Call.Status.busy

        case .connectivityError, .securityError, .permissionDenied, .callKitFailed:
            L10n.Call.Status.failed

        case .none:
            L10n.Call.Status.finished
        }
    }
}

private func shouldShowDuration(_ call: Call) -> Bool {
    if call.status == .connected { return true }
    return call.status == .finished && call.finishReason == .ended
}

private func shouldShowRetryButtons(_ call: Call) -> Bool {
    guard call.status == .finished else {
        return false
    }

    switch call.finishReason {
    case .busy, .connectivityError, .securityError, .permissionDenied, .callKitFailed:
        return true

    case .retracted:
        return call.direction == .outgoing

    case .acceptedElsewhere, .ended, .none:
        return false
    }
}

private final class CallDuration: ObservableObject {
    private var timerCancellable: AnyCancellable?

    @Published private var tick = Date()

    deinit {
        stopTimer()
    }

    func setRunning(_ isRunning: Bool) {
        if isRunning {
            startTimerIfNeeded()
        } else {
            stopTimer()
        }
    }

    func formattedDuration(for call: Call) -> String {
        guard let connectedAt = call.connectedAt else {
            return "00:00"
        }

        let endDate = call.finishedAt ?? tick
        let duration = max(0, endDate.timeIntervalSince(connectedAt))
        return formatDuration(duration)
    }

    private func startTimerIfNeeded() {
        guard timerCancellable == nil else {
            return
        }

        tick = Date()
        timerCancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] date in
                self?.tick = date
            }
    }

    private func stopTimer() {
        timerCancellable?.cancel()
        timerCancellable = nil
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = Int(duration)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }
}

private struct CallActionsView: View {
    let call: Call

    var body: some View {
        if shouldShowRetryButtons(call) {
            onErrorButtons
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        } else {
            onCallButtons
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        }
    }

    private var onCallButtons: some View {
        HStack(spacing: UIConstants.bigSpacing) {
            if call.media == .video {
                SharedIconCircleButton(
                    icon: Image(systemName: "arrow.triangle.2.circlepath"),
                    iconColor: Color.Material.Text.primaryButton,
                    backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                    title: L10n.Call.Action.flip,
                    isEnabled: !call.isEndingOrFinished && call.status != .ending
                ) {
                    Task {
                        await appStore.send(.call(.control(.switchCamera)))
                    }
                }

                SharedIconCircleButton(
                    icon: Image(systemName: "video.fill"),
                    iconColor: Color.Material.Text.primaryButton,
                    backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                    title: L10n.Call.Action.video,
                    isEnabled: !call.isEndingOrFinished && call.status != .ending
                ) {
                    if call.isVideoEnabled {
                        Task {
                            await appStore.send(.call(.control(.disableVideo)))
                        }
                    } else {
                        Task {
                            await appStore.send(.call(.control(.enableVideo)))
                        }
                    }
                }
            } else {
                SharedIconCircleButton(
                    icon: Image(systemName: "speaker.wave.3"),
                    iconColor: Color.Material.Text.primaryButton,
                    backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                    title: L10n.Call.Action.audio,
                    isEnabled: !call.isEndingOrFinished && call.status != .ending
                ) {
                    Task {
                        await appStore.send(.call(.control(.switchSpeaker)))
                    }
                }
            }

            SharedIconCircleButton(
                icon: Image(systemName: "microphone.slash.fill"),
                iconColor: Color.Material.Text.primaryButton,
                backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                title: L10n.Call.Action.mute,
                isEnabled: !call.isEndingOrFinished && call.status != .ending
            ) {
                if call.isMuted {
                    Task {
                        await appStore.send(.call(.control(.unmute)))
                    }
                } else {
                    Task {
                        await appStore.send(.call(.control(.mute)))
                    }
                }
            }

            SharedIconCircleButton(
                icon: Image(systemName: "phone.down.fill"),
                iconColor: Color.Material.Text.primaryButton,
                backgroundColor: Color.Rainbow.red800,
                title: L10n.Call.Action.end,
                isEnabled: !call.isEndingOrFinished && call.status != .ending
            ) {
                Task {
                    await appStore.send(.call(.control(.endCall)))
                }
            }
        }
    }

    private var onErrorButtons: some View {
        HStack(spacing: UIConstants.bigSpacing) {
            SharedIconCircleButton(
                icon: Image(systemName: "arrow.clockwise"),
                iconColor: Color.Material.Text.primaryButton,
                backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                title: L10n.Call.Action.recall,
                isEnabled: true
            ) {
                Task {
                    await appStore.send(.call(.outgoing(.start(call.peer, call.media, call.name, call.ownerBareJid))))
                }
            }

            SharedIconCircleButton(
                icon: Image(systemName: "x.circle"),
                iconColor: Color.Material.Text.primaryButton,
                backgroundColor: Color.Rainbow.red800,
                title: L10n.Call.Action.end,
                isEnabled: true
            ) {
                Task {
                    await appStore.send(.call(.clean))
                }
            }
        }
    }
}
