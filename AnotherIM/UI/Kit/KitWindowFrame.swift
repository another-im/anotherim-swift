import SwiftUI
import UIKit

/// Where a view is in the window, and its environment, read from a view laid under it when asked: a list cell is a
/// hosting view of its own, where SwiftUI's global space is the cell's and is not told of the list's scroll.
@MainActor
final class KitWindowFrame {
    private weak var view: UIView?
    private weak var masked: CALayer?
    /// the environment where the view stands, kept by the probe, for what is shown over the window from it
    private(set) var environment = EnvironmentValues()

    /// it stands under `kitTextCap`: its menu grows with the text, its lifted copy does not
    var isCapped: Bool {
        environment.kitFullTypeSize != nil
    }

    var window: UIWindow? {
        view?.window
    }

    /// the view laid under it, by `KitWindowFrameProbe` or `KitHoldAnchor`
    func place(_ view: UIView, environment: EnvironmentValues) {
        self.view = view
        // read by name, or a new size under the cap does not bring the view back here
        _ = environment.kitFullTypeSize
        self.environment = environment
    }

    var rect: CGRect {
        guard let view, view.window != nil else { return .zero }
        return view.convert(view.bounds, to: nil)
    }

    /// hides what is drawn over the view where it is drawn in, while a lifted copy stands for it: a hole in a mask
    /// on that layer, so nothing in it is drawn again
    func hidesDrawing(_ hides: Bool) {
        masked?.mask = nil
        masked = nil
        guard hides, let view, let container = view.kitDrawnIn else { return }
        let hole = UIBezierPath(rect: container.bounds)
        hole.append(UIBezierPath(rect: view.convert(view.bounds, to: container)))
        let mask = CAShapeLayer()
        mask.frame = container.bounds
        mask.path = hole.cgPath
        mask.fillRule = .evenOdd
        container.layer.mask = mask
        masked = container.layer
    }
}

/// laid under a view, for its place in the window
struct KitWindowFrameProbe: UIViewRepresentable {
    let frame: KitWindowFrame

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        frame.place(view, environment: context.environment)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        frame.place(view, environment: context.environment)
    }
}
