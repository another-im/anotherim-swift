import UIKit

extension UIViewController {
    var rootViewController: UIViewController? {
        let connectedScenes = UIApplication.shared.connectedScenes
        let windowScene = connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
        return windowScene?.keyWindow?.rootViewController
    }
}
