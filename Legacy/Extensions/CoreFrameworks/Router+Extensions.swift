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
            ignoreSafeArea: false
        ) {
            SharedStatusToast(type: type)
                .padding(UIConstants.defaultPadding)
        }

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
            transition: .move(edge: .bottom),
            animation: .smooth,
            alignment: .center,
            backgroundColor: .clear,
            dismissOnBackgroundTap: false,
            ignoreSafeArea: true
        ) {
            PinCodeScreen(
                pinCorrect: pinCorrect
            )
        }
    }
}
