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
                call = stateCall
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
                title: call.status == .connected ? duration.formattedDuration : call.status.label,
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
    @Binding var call: Call

    var body: some View {
        Text("Im a video call")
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

extension Call.Status {
    var label: String {
        switch self {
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
        //     L10n.Call.Status.busy
        //
        // case .hold:
        //     L10n.Call.Status.hold
        //
        // case .failed:
        //     L10n.Call.Status.failed
        //

        case .finished:
            L10n.Call.Status.finished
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

private struct CallActionsView: View {
    @Environment(\.router) var router

    @Binding var call: Call

    var body: some View {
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

                SharedIconCircleButton(
                    icon: Image(systemName: "video.fill"),
                    iconColor: Color.Material.Text.primaryButton,
                    backgroundColor: Color.Material.Text.primaryButton.opacity(0.6),
                    title: L10n.Call.Action.video,
                    isEnabled: call.status != .finished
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
        .padding(.horizontal, 16)
        .padding(.bottom, 32)
    }
}

// struct ActiveCallScreen: View {
//     @Environment(\.router) var router
//
//     @State var participant: String = ""
//
//     @State private var callDuration: TimeInterval = 0
//     @State private var formattedDuration: String = "00:00"
//     @State private var timerCancellable: AnyCancellable?
//
//     @State private var isLocalVideoAvailable = false
//     @State private var isRemoteVideoAvailable = false
//
//     var body: some View {
//         VStack {
//             Spacer()
//
//             CallUserView(
//                 username: "username",
//                 title: "", // status == .active ? formattedDuration : status.label,
//                 isAnimating: true // status != .finished
//             )
//
//             Spacer()
//
//             RTCMTLRendererView(kind: .local)
//                 .frame(maxWidth: .infinity, maxHeight: .infinity)
//
//             RTCMTLRendererView(kind: .remote)
//                 .frame(maxWidth: .infinity, maxHeight: .infinity)
//
//             // CallActionsView(
//             //     status: $status
//             // )
//         }
//         .padding(UIConstants.defaultPadding)
//         .gradientBackground()
//         .navigationBarBackButtonHidden()
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbarBackground(.hidden, for: .navigationBar)
//         .toolbar {
//             SharedNavBarButton(
//                 placement: .navigation,
//                 image: Image(systemName: "chevron.left")
//             ) {
//                 router.dismissScreen()
//             }
//
//             SharedNavBarButton(
//                 placement: .topBarTrailing,
//                 image: Image(systemName: "person.fill.badge.plus")
//             ) {}
//         }
//         .task {
//             // try? await Task.sleep(for: .seconds(2))
//             // status = .connecting
//             //
//             // try? await Task.sleep(for: .seconds(2))
//             // startTimer()
//             // status = .active
//             for await state in await appStore.stateStream() {
//                 guard let call = state.callState.activeCall else { continue }
//
//                 // for local video rendering
//                 if isLocalVideoAvailable != call.isLocalVideoAvailable {
//                     isLocalVideoAvailable = call.isLocalVideoAvailable
//                     await appStore.send(.call(.video(.attachLocalRenderer)))
//                 }
//
//                 // for remote video rendering
//                 if isRemoteVideoAvailable != call.isRemoteVideoAvailable {
//                     isRemoteVideoAvailable = call.isRemoteVideoAvailable
//                     await appStore.send(.call(.video(.attachRemoteRenderer)))
//                 }
//             }
//         }
//         .onDisappear {
//             stopTimer()
//         }
//     }
//
//     // MARK: - Timer Logic
//
//     private func startTimer() {
//         timerCancellable = Timer.publish(every: 1.0, on: .main, in: .common)
//             .autoconnect()
//             .sink { _ in
//                 callDuration += 1
//                 formattedDuration = formatDuration(callDuration)
//             }
//     }
//
//     private func stopTimer() {
//         timerCancellable?.cancel()
//         timerCancellable = nil
//     }
//
//     private func formatDuration(_ duration: TimeInterval) -> String {
//         let totalSeconds = Int(duration)
//         let hours = totalSeconds / 3600
//         let minutes = (totalSeconds % 3600) / 60
//         let seconds = totalSeconds % 60
//
//         if hours > 0 {
//             return String(format: "%d:%02d:%02d", hours, minutes, seconds)
//         } else {
//             return String(format: "%02d:%02d", minutes, seconds)
//         }
//     }
// }
