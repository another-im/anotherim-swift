import another_xmpp_swift
import Combine
import SwiftUI

struct CallType {
    enum CallDirection {
        case outgoing
        case incoming
    }

    let direction: CallDirection
    let medium: CallMedium
}

struct ActiveCallScreen: View {
    @Environment(\.router) var router

    // let type: CallType
    // @State private var status: CallStatus = .ringing

    @State var callType: CallType
    @State var participant: String

    @State private var callDuration: TimeInterval = 0
    @State private var formattedDuration: String = "00:00"
    @State private var timerCancellable: AnyCancellable?

    init(callType: CallType, participant: String) {
        _callType = State(initialValue: callType)
        _participant = State(initialValue: participant)
    }

    var body: some View {
        VStack {
            Spacer()

            CallUserView(
                username: "username",
                title: "", // status == .active ? formattedDuration : status.label,
                isAnimating: true // status != .finished
            )

            Spacer()

            // CallActionsView(
            //     status: $status
            // )
        }
        .padding(UIConstants.defaultPadding)
        .gradientBackground()
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left")
            ) {
                router.dismissScreen()
            }

            SharedNavBarButton(
                placement: .topBarTrailing,
                image: Image(systemName: "person.fill.badge.plus")
            ) {}
        }
        .task {
            // try? await Task.sleep(for: .seconds(2))
            // status = .connecting
            //
            // try? await Task.sleep(for: .seconds(2))
            // startTimer()
            // status = .active
        }
        .onDisappear {
            stopTimer()
        }
    }

    // MARK: - Timer Logic

    private func startTimer() {
        timerCancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                callDuration += 1
                formattedDuration = formatDuration(callDuration)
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

// private struct CallActionsView: View {
//     @Environment(\.router) var router
//
//     @Binding var status: CallStatus
//
//     var body: some View {
//         HStack(spacing: UIConstants.bigSpacing) {
//             SharedIconCircleButton(
//                 icon: Image(systemName: "headphones"),
//                 iconColor: Color.Material.Text.primaryButton,
//                 backgroundColor: Color.Material.Text.primaryButton.opacity(0.3),
//                 title: L10n.Call.Action.audio,
//                 isEnabled: status != .finished
//             ) {}
//
//             SharedIconCircleButton(
//                 icon: Image(systemName: "video.fill"),
//                 iconColor: Color.Material.Text.primaryButton,
//                 backgroundColor: Color.Material.Text.primaryButton.opacity(0.3),
//                 title: L10n.Call.Action.video,
//                 isEnabled: status != .finished
//             ) {}
//
//             SharedIconCircleButton(
//                 icon: Image(systemName: "microphone.slash.fill"),
//                 iconColor: Color.Material.Text.primaryButton,
//                 backgroundColor: Color.Material.Text.primaryButton.opacity(0.3),
//                 title: L10n.Call.Action.mute,
//                 isEnabled: status != .finished
//             ) {}
//
//             SharedIconCircleButton(
//                 icon: Image(systemName: "phone.down.fill"),
//                 iconColor: Color.Material.Text.primaryButton,
//                 backgroundColor: Color.Rainbow.red800,
//                 title: L10n.Call.Action.end,
//                 isEnabled: status != .finished
//             ) {
//                 Task { @MainActor in
//                     status = .finished
//                     try? await Task.sleep(for: .seconds(2))
//                     router.dismissScreen()
//                 }
//             }
//         }
//     }
// }

// // MARK: - Type of Call
//
// enum CallType {
//     case audio
//     case video
// }
//
// // MARK: - Status of Call
//
// enum CallStatus: Equatable {
//     case ringing
//     case connecting
//     case reconnecting
//     case active
//     case busy
//     case hold
//     case failed
//     case finished
// }
//
// // UI
// extension CallStatus {
//     var label: String {
//         switch self {
//         case .ringing:
//             L10n.Call.Status.ringing
//
//         case .connecting:
//             L10n.Call.Status.connecting
//
//         case .reconnecting:
//             L10n.Call.Status.reconnecting
//
//         case .active:
//             L10n.Call.Status.active
//
//         case .busy:
//             L10n.Call.Status.busy
//
//         case .hold:
//             L10n.Call.Status.hold
//
//         case .failed:
//             L10n.Call.Status.failed
//
//         case .finished:
//             L10n.Call.Status.finished
//         }
//     }
// }
