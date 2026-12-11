import SwiftUI
import UIKit

/// Where a view is in the window, and its environment, read from a view laid under it when asked: a list cell is a
/// hosting view of its own, where SwiftUI's global space is the cell's and is not told of the list's scroll.
@MainActor
final class KitWindowFrame {
    fileprivate weak var view: UIView?
    /// the environment where the view stands, kept by the probe, for what is shown over the window from it
    fileprivate(set) var environment = EnvironmentValues()

    var window: UIWindow? {
        view?.window
    }

    var rect: CGRect {
        guard let view, view.window != nil else { return .zero }
        return view.convert(view.bounds, to: nil)
    }
}

/// laid under a view, for its place in the window
struct KitWindowFrameProbe: UIViewRepresentable {
    let frame: KitWindowFrame

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        frame.view = view
        frame.environment = context.environment
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        frame.view = view
        frame.environment = context.environment
    }
}
