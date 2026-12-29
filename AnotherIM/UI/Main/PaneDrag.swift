import SwiftUI

/// A drag of the line between two columns, done past SwiftUI: its pass over the window is half a frame on its own. The
/// line is where the pointer is on every frame; the columns follow it one a frame, and what is not yet laid out is in
/// the ground of the column it falls to. SwiftUI hears of the width once, when the drag is over.
@MainActor final class PaneDrag: NSObject {
    /// in the line's place, no wider than it
    weak var host: UIView?
    private(set) var width: CGFloat?
    private var moved: CGFloat = 0
    /// the trailing column first: it lies over the leading one
    private var sides: [Side] = []
    /// the side laid out last
    private var last = 1
    private var line: UIView?
    private var link: CADisplayLink?

    struct Grounds {
        let leading: Color
        let trailing: Color
    }

    private struct Side {
        let isLeft: Bool
        let ground: UIView
        let columns: [(view: UIView, frame: CGRect)]
        var laid: CGFloat = 0

        /// the columns with the line `moved` from where it was
        func lay(_ moved: CGFloat) {
            for (view, frame) in columns {
                view.frame = CGRect(
                    x: isLeft ? frame.minX : frame.minX + moved, y: frame.minY,
                    width: frame.width + (isLeft ? moved : -moved), height: frame.height
                )
            }
        }
    }

    func move(_ moved: CGFloat, to width: CGFloat, grounds: Grounds) {
        if self.width == nil { begin(grounds) }
        self.width = width
        self.moved = moved
        place()
    }

    func end() {
        link?.invalidate()
        link = nil
        // as SwiftUI left them, for it to lay them out from
        for side in sides {
            side.lay(0)
            side.ground.removeFromSuperview()
        }
        sides = []
        line?.removeFromSuperview()
        line = nil
        width = nil
        moved = 0
        last = 1
    }

    private func begin(_ grounds: Grounds) {
        guard let host, let root = host.window?.rootViewController else { return }
        let isRightToLeft = host.effectiveUserInterfaceLayoutDirection == .rightToLeft
        sides = [(grounds.trailing, isRightToLeft), (grounds.leading, !isRightToLeft)].map { color, isLeft in
            let ground = UIView()
            ground.backgroundColor = UIColor(color)
            host.addSubview(ground)
            return Side(isLeft: isLeft, ground: ground, columns: Self.columns(in: root, beside: host, isLeft: isLeft).map { ($0, $0.frame) })
        }
        let line = UIView()
        line.backgroundColor = UIColor(SharedStyle.Colors.Shape.separator)
        host.addSubview(line)
        self.line = line
        let link = CADisplayLink(target: self, selector: #selector(layNext))
        let most = Float(host.window?.screen.maximumFramesPerSecond ?? 60)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, most), maximum: most, preferred: most)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Each column is a stack of its own: those that end at the line, or begin at it. SwiftUI holds a stack in a view
    /// that gives it its size, so that one is framed.
    private static func columns(in controller: UIViewController, beside host: UIView, isLeft: Bool) -> [UIView] {
        if controller is UINavigationController, let view = controller.viewIfLoaded?.superview, view.window != nil {
            let frame = view.convert(view.bounds, to: host)
            if abs(isLeft ? frame.maxX : frame.minX - host.bounds.width) < 1 {
                return isSeen(view) ? [view] : []
            }
        }
        return controller.children.flatMap { columns(in: $0, beside: host, isLeft: isLeft) }
    }

    private static func isSeen(_ view: UIView) -> Bool {
        sequence(first: view, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0 }
    }

    /// one column a frame, by turns
    @objc func layNext() {
        guard let next = (1 ... 2).lazy.map({ (self.last + $0) % 2 }).first(where: { self.sides[$0].laid != self.moved }) else { return }
        last = next
        sides[next].lay(moved)
        sides[next].laid = moved
        place()
    }

    private func place() {
        guard let host, sides.count == 2 else { return }
        let bounds = host.bounds
        line?.frame = bounds.offsetBy(dx: moved, dy: 0)
        for (index, side) in sides.enumerated() {
            // the trailing column covers what the leading one has laid out under it, never the other way
            let edges = index == 0 ? [side.laid] : sides.map(\.laid)
            let edge = side.isLeft ? min(edges.min() ?? moved, moved) : max(edges.max() ?? moved, moved)
            side.ground.frame = side.isLeft
                ? CGRect(x: edge, y: 0, width: moved - edge, height: bounds.height)
                : CGRect(x: moved + bounds.width, y: 0, width: edge - moved, height: bounds.height)
        }
    }
}

struct PaneDragHost: UIViewRepresentable {
    let drag: PaneDrag

    func makeUIView(context _: Context) -> UIView {
        UIView()
    }

    func updateUIView(_ view: UIView, context _: Context) {
        drag.host = view
    }
}
