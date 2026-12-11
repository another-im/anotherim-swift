import SwiftUI
import UIKit

/// Where the kit's own menus are shown: a hosting controller of their own put over whatever is in front of the window,
/// the opener's environment handed to it once. A SwiftUI cover from a sheet's row was drawn anew, its menu opening
/// again, each time the screen under the sheet was drawn; this one is touched by nothing but its own state.
@MainActor
final class KitMenuCover {
    private weak var host: UIViewController?
    private var onClosed: (() -> Void)?

    var isOpen: Bool {
        host != nil
    }

    /// shown over the front of `window`, or of the key window when the opener has none yet
    func open(_ content: some View, environment: EnvironmentValues, in window: UIWindow?, onClosed: @escaping () -> Void) {
        guard host == nil, let front = Self.front(of: window) else { return }
        let controller = UIHostingController(rootView: content.environment(\.self, environment))
        controller.view.backgroundColor = .clear
        controller.modalPresentationStyle = .overFullScreen
        self.onClosed = onClosed
        host = controller
        front.present(controller, animated: false)
    }

    func close() {
        guard let host else { return }
        self.host = nil
        let closed = onClosed
        onClosed = nil
        guard let presenter = host.presentingViewController else { return closed?() ?? () }
        presenter.dismiss(animated: false) { closed?() }
    }

    private static func front(of window: UIWindow?) -> UIViewController? {
        let window = window ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var front = window?.rootViewController
        while let next = front?.presentedViewController, !next.isBeingDismissed {
            front = next
        }
        return front
    }
}
