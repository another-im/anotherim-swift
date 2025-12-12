import Foundation
import SwiftfulRouting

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
