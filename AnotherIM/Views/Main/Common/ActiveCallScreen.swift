import another_xmpp_swift
import Combine
import SwiftUI

// MARK: General call Screen
struct ActiveCallScreen: View {
    @Environment(\.router) var router
    @State private var call: Call

    init(call: Call) {
        _call = State(initialValue: call)
    }

    var body: some View {
        Group {
            if call.media == .video {
                VideoCallView(call: $call)
            } else {
                AudioCallView(call: $call)
            }
        }
        .gradientBackground()
        .task {
            for await state in await appStore.stateStream() {
                guard let stateCall = state.callState.activeCall else { continue }
                if call != stateCall {
                    call = stateCall
                }
            }
        }
    }
}

// MARK: Audio call layout
private struct AudioCallView: View {
    @Binding var call: Call
    @StateObject var duration = CallDuration()

    var body: some View {
        VStack {
            Spacer()
            CallUserView(
                username: call.name,
                title: call.status == .connected ? duration.formattedDuration : callLabel(call),
                isAnimating: call.status != .finished
            )

            Spacer()
            CallActionsView(call: $call)
        }
        .frame(maxWidth: .infinity)
        .ignoresSafeArea()
        .gradientBackground()
    }
}

// MARK: Video call layout
private struct VideoCallView: View {
    private enum FullscreenRenderer: Equatable {
        case local
        case remote
    }

    @Binding var call: Call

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
                .opacity(1)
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
                    alignment: fullscreened == .remote ? .center : .bottomTrailing
                )
                .zIndex(fullscreened == .remote ? 2 : 3)

            if isControlsVisible {
                CallActionsView(call: $call)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(10)
            }
        }
        .background(.black)
        .task {
            for await state in await appStore.stateStream() {
                guard let activeCall = state.callState.activeCall else { continue }

                if isLocalVideoAvailable != activeCall.isLocalVideoAvailable {
                    isLocalVideoAvailable = activeCall.isLocalVideoAvailable
                    await appStore.send(.call(.video(.attachLocalRenderer)))
                }

                if isRemoteVideoAvailable != activeCall.isRemoteVideoAvailable {
                    isRemoteVideoAvailable = activeCall.isRemoteVideoAvailable
                    await appStore.send(.call(.video(.attachRemoteRenderer)))
                }
            }
        }
        .onChange(of: isRemoteVideoAvailable) { old, new in
            if old == false, new == true {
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

    @ViewBuilder private static func makeLocal() -> RTCMTLRendererView {
        RTCMTLRendererView(kind: .local, isMirrored: false)
    }

    @ViewBuilder private static func makeRemote() -> RTCMTLRendererView {
        RTCMTLRendererView(kind: .remote, isMirrored: false)
    }
}

// MARK: Helpers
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
    case .prepared, .reported, .connecting:
        L10n.Call.Status.connecting

    case .ringing:
        L10n.Call.Status.ringing

    case .connected:
        L10n.Call.Status.active

        // case .reconnecting:
        //     L10n.Call.Status.reconnecting
        //
        // case .busy:
        //
        // case .hold:
        //     L10n.Call.Status.hold
        //
        // case .failed:
        //

    case .finished:
        switch call.finishReason {
        case .ended, .retracted:
            L10n.Call.Status.finished

        case .busy:
            L10n.Call.Status.busy

        case .connectivityError:
            L10n.Call.Status.failed

        default:
            L10n.Call.Status.failed
        }
    }
}

private final class CallDuration: ObservableObject {
    private var callDuration: TimeInterval = 0
    private var timerCancellable: AnyCancellable?

    @Published private(set) var formattedDuration = "00:00"

    init() {
        startTimer()
    }

    deinit {
        stopTimer()
    }

    private func startTimer() {
        timerCancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                self.callDuration += 1
                self.formattedDuration = self.formatDuration(self.callDuration)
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

// MARK: - Buttons
private struct CallActionsView: View {
    @Environment(\.router) var router

    @Binding var call: Call

    var body: some View {
        if call.status == .finished, [.busy].contains(call.finishReason) {
            onErrorButtons
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        } else {
            onCallButtons
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        }
    }

    @ViewBuilder private var onCallButtons: some View {
        HStack(spacing: UIConstants.bigSpacing) {
            if call.media == .video {
                SharedIconCircleButton(
                    icon: Image(systemName: "arrow.triangle.2.circlepath"),
                    iconColor: Color.Material.Text.primaryButton,
                    backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                    title: L10n.Call.Action.flip,
                    isEnabled: call.status != .finished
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
                    isEnabled: false // TODO: temporary disabled, check camera behaviour in WebRTC wrapper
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
                    isEnabled: call.status != .finished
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
                isEnabled: call.status != .finished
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
                isEnabled: call.status != .finished
            ) {
                Task {
                    await appStore.send(.call(.control(.endCall)))
                }
            }
        }
    }

    @ViewBuilder private var onErrorButtons: some View {
        HStack(spacing: UIConstants.bigSpacing) {
            SharedIconCircleButton(
                icon: Image(systemName: "arrow.clockwise"),
                iconColor: Color.Material.Text.primaryButton,
                backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                title: L10n.Call.Action.recall,
                isEnabled: true
            ) {
                // call again
                Task {
                    await appStore.send(.call(.outgoing(.start(call.peer, call.media, call.name))))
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
