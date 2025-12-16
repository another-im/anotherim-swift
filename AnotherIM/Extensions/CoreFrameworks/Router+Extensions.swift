import SwiftUI
import SwiftfulRouting

// MARK: - Status Toast

@MainActor
extension Router {
    func showStatusToast(
        _ type: SharedStatusToast.ToastType
    ) {
        showModal(
            id: "statusToast",
            transition: .move(edge: .top).combined(with: .opacity),
            animation: .spring(response: 0.4, dampingFraction: 0.9, blendDuration: 0.0),
            alignment: .top,
            backgroundColor: .clear,
            dismissOnBackgroundTap: true,
            ignoreSafeArea: false,
            destination: {
                SharedStatusToast(type: type)
                    .padding(UIConstants.defaultPadding)
            }
        )

        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type.feedback)

        Task {
            try? await Task.sleep(for: .seconds(3))
            dismissModal(id: "statusToast")
        }
    }
}

// MARK: - Pin Code

@MainActor
extension Router {
    func showPinCodeScreen(
        pinCorrect: @escaping (String) -> (Bool)
    ) {
        showModal(
            id: "pinCodeScreen",
            transition: .opacity,
            animation: .easeInOut,
            alignment: .center,
            backgroundColor: .clear,
            dismissOnBackgroundTap: false,
            ignoreSafeArea: true,
            destination: {
                PinCodeScreen(
                    pinCorrect: pinCorrect
                )
            }
        )
    }
}

// MARK: - Calls

enum CallModalConfiguration {
    static let outgoingModalId = "outgoingCall"
    static let incomingModalId = "incomingCall"
}

@MainActor
extension Router {
    func showOutgoingCall(
        type: CallType
    ) {
        showModal(
            id: CallModalConfiguration.outgoingModalId,
            transition: .opacity,
            animation: .easeInOut,
            alignment: .center,
            backgroundColor: .clear,
            dismissOnBackgroundTap: false,
            ignoreSafeArea: true
        ) {
            OutgoingCallScreen(
                type: type
            )
        }
    }

    func showIncomingCall(
        type: CallType
    ) {
        showModal(
            id: CallModalConfiguration.incomingModalId,
            transition: .opacity,
            animation: .easeInOut,
            alignment: .center,
            backgroundColor: .clear,
            dismissOnBackgroundTap: false,
            ignoreSafeArea: true
        ) {
            IncomingCallScreen(
                type: type
            )
        }
    }

    func startCall(
        type: CallType
    ) {
        dismissModal(id: CallModalConfiguration.incomingModalId)
        dismissModal(id: CallModalConfiguration.outgoingModalId)
    }
}
