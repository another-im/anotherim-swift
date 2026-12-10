import SwiftUI
import UIKit

/// Where a view is in the window, read from a view laid under it when asked: a list cell is a hosting view of its
/// own, where SwiftUI's global space is the cell's and is not told of the list's scroll.
@MainActor
final class KitWindowFrame {
    fileprivate weak var view: UIView?

    var rect: CGRect {
        guard let view, view.window != nil else { return .zero }
        return view.convert(view.bounds, to: nil)
    }
}

/// laid under a view, for its place in the window
struct KitWindowFrameProbe: UIViewRepresentable {
    let frame: KitWindowFrame

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        frame.view = view
        return view
    }

    func updateUIView(_ view: UIView, context _: Context) {
        frame.view = view
    }
}
