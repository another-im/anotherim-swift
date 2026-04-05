import Combine
import SwiftUI
import UIKit

@MainActor
final class KeyboardObserver: ObservableObject {
    @Published private(set) var height: CGFloat = 0

    private var cancellables: Set<AnyCancellable> = []

    init() {
        let willChangeFrame = NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillChangeFrameNotification
        )

        let willHide = NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification
        )

        willChangeFrame
            .merge(with: willHide)
            .compactMap { notification in
                Self.keyboardHeight(from: notification)
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newHeight in
                self?.height = newHeight
            }
            .store(in: &cancellables)
    }

    private static func keyboardHeight(from notification: Notification) -> CGFloat? {
        guard
            let userInfo = notification.userInfo,
            let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first,
            let window = windowScene.windows.first(where: \.isKeyWindow)
        else {
            return nil
        }

        let endFrameInWindow = window.convert(endFrame, from: nil)
        let overlap = max(0, window.bounds.maxY - endFrameInWindow.minY)

        return max(0, overlap - window.safeAreaInsets.bottom)
    }
}
