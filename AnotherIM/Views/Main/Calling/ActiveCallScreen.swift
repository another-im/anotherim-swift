import SwiftUI

struct ActiveCallScreen: View {
    @Environment(\.router) var router

    let type: CallType

    @State private var callDuration: TimeInterval = 0
    @State private var timer: Timer?

    var body: some View {
        VStack {
            Group {
                switch type {
                case .audio:
                    VoiceCallScreen(
                        username: "username",
                        durationString: type.activeTitle(
                            duration: formatDuration(callDuration)
                        )
                    )

                case .video:
                    EmptyView()
                }
            }
        }
        .gradientBackground()
        .navigationBarBackButtonHidden()
        .toolbar(.hidden)
        .onAppear {
            startTimer()
        }
        .onDisappear {
            stopTimer()
        }
    }

    // MARK: - Timer Logic

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                callDuration += 1
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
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

private struct VoiceCallScreen: View {
    @Environment(\.router) var router

    let username: String
    let durationString: String

    var body: some View {
        VStack {
            Spacer()

            CallUserView(
                username: username,
                icon: CallType.audio.icon,
                title: durationString
            )

            SharedIconCircleButton(
                icon: Image(systemName: "phone.down.fill"),
                iconColor: Color.Material.Text.primaryButton,
                backgroundColor: Color.Rainbow.red800
            ) {
                router.dismissScreen()
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(UIConstants.defaultPadding)
    }
}
