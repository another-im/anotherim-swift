import SwiftUI
import UIKit

enum Vibration: String {
    case error
    case success

    func vibrate() {
        Task {
            switch self {
            case .error:
                await UINotificationFeedbackGenerator().notificationOccurred(.error)

            case .success:
                await UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }
}
