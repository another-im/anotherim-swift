import SwiftUI
import UIKit

/// laid under a view: its place in the window (`KitWindowFrame`) and the long press that opens its own menu, run by
/// UIKit on the window over the view's frame, outside SwiftUI's gestures; a button inside the view would win a
/// SwiftUI gesture of the view, as a picture in a bubble did, where the system's context menu gave way to none;
/// on the mac a right click opens it instead (`KitRightClick`), at the pointer, and the hold is off
struct KitHoldAnchor: UIViewRepresentable {
    let frame: KitWindowFrame
    var isEnabled = true
    let onHold: () -> Void
    /// the right click, with the pointer in the window; none leaves the right click to the system
    var onSecondaryClick: ((CGPoint) -> Void)?

    func makeUIView(context: Context) -> KitHoldAnchorView {
        let view = KitHoldAnchorView()
        update(view, context: context)
        return view
    }

    func updateUIView(_ view: KitHoldAnchorView, context: Context) {
        update(view, context: context)
    }

    private func update(_ view: KitHoldAnchorView, context: Context) {
        frame.place(view, environment: context.environment)
        view.hold.isEnabled = isEnabled && !KitHoldAnchorView.isMac
        view.hold.onHold = onHold
        view.rightClick = isEnabled ? onSecondaryClick : nil
    }

    static func dismantleUIView(_ view: KitHoldAnchorView, coordinator _: ()) {
        view.hold.view?.removeGestureRecognizer(view.hold)
    }
}

final class KitHoldAnchorView: UIView {
    static let isMac = ProcessInfo.processInfo.isMacCatalystApp

    let hold = KitHoldRecognizer()
    /// the right click's action while the view takes one (`KitRightClick`)
    var rightClick: ((CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        hold.anchor = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        hold.view?.removeGestureRecognizer(hold)
        window?.addGestureRecognizer(hold)
        if Self.isMac, window != nil, let container = kitDrawnIn { KitRightClick.attach(self, to: container) }
    }
}

/// the hold of one view: only a touch inside it, on what it is drawn in, not on a sheet or menu over it; the
/// view's own taps and text selection wait for it to fail, as they did for the system's context menu
final class KitHoldRecognizer: UILongPressGestureRecognizer, UIGestureRecognizerDelegate {
    weak var anchor: UIView?
    var onHold: () -> Void = {}
    /// the tick every hold menu gives as it opens, as the chat list's row does
    private let tick = UIImpactFeedbackGenerator(style: .medium)

    init() {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(changed))
        minimumPressDuration = SharedStyle.Motion.hold
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        tick.prepare()
    }

    @objc private func changed() {
        guard state == .began else { return }
        tick.impactOccurred()
        onHold()
    }

    private var container: UIView? {
        anchor?.kitDrawnIn
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let anchor, anchor.window != nil, let hit = touch.view, let container else { return false }
        guard anchor.bounds.contains(touch.location(in: anchor)) else { return false }
        return anchor.isDescendant(of: hit) || hit.isDescendant(of: container)
    }

    /// a hold menu inside this one's view (a reaction under a bubble) opens rather than this one
    func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard let other = other as? KitHoldRecognizer, other !== self, let mine = anchor, let theirs = other.anchor else { return false }
        let outer = mine.convert(mine.bounds, to: nil)
        let inner = theirs.convert(theirs.bounds, to: nil)
        return outer != inner && outer.contains(inner)
    }

    /// a button's tap or the text's selection inside the view, not a swipe or the list's scroll; outside a list
    /// cell the taps are the hosting view's the anchor stands in, above what it is drawn in: a held button must
    /// not act as the finger lifts
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard !(other is KitHoldRecognizer), !(other is UIPanGestureRecognizer), let view = other.view, let container else { return false }
        if view.isDescendant(of: container) { return true }
        return !(container is UICollectionViewCell) && !(view is UIScrollView) && !(view is UIWindow) && anchor?.isDescendant(of: view) == true
    }
}

/// the mac's right click reaches a context menu interaction and not a gesture recognizer of the window, so the view an
/// anchor is drawn in gets one that shows no menu of its own and opens the innermost anchor's at the pointer, an inner
/// view with a menu of its own (a reaction) before the bubble around it
final class KitRightClick: NSObject, UIContextMenuInteractionDelegate {
    private static var key: UInt8 = 0
    private let anchors = NSHashTable<KitHoldAnchorView>.weakObjects()

    static func attach(_ anchor: KitHoldAnchorView, to container: UIView) {
        let known = objc_getAssociatedObject(container, &key) as? KitRightClick
        let clicks = known ?? KitRightClick()
        if known == nil {
            objc_setAssociatedObject(container, &key, clicks, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            container.addInteraction(UIContextMenuInteraction(delegate: clicks))
        }
        clicks.anchors.add(anchor)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let view = interaction.view else { return nil }
        let point = view.convert(location, to: nil)
        let inner = anchors.allObjects
            .filter { $0.window === view.window && $0.rightClick != nil && $0.convert($0.bounds, to: nil).contains(point) }
            .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        if let inner, let open = inner.rightClick { DispatchQueue.main.async { open(point) } }
        return nil
    }
}

extension UIView {
    /// what a view laid under a SwiftUI view is drawn in: its list cell, else the view beside it
    var kitDrawnIn: UIView? {
        sequence(first: self, next: \.superview).first { $0 is UICollectionViewCell } ?? superview
    }
}
