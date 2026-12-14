import SwiftUI
import UIKit

/// laid under a view: its place in the window (`KitWindowFrame`) and the long press that opens its own menu, run by
/// UIKit on the window over the view's frame, outside SwiftUI's gestures; a button inside the view would win a
/// SwiftUI gesture of the view, as a picture in a bubble did, where the system's context menu gave way to none;
/// on the mac a right click opens it instead, at the pointer, and the hold is off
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
        view.click.isEnabled = isEnabled && onSecondaryClick != nil
        view.click.onClick = onSecondaryClick ?? { _ in }
    }

    static func dismantleUIView(_ view: KitHoldAnchorView, coordinator _: ()) {
        view.hold.view?.removeGestureRecognizer(view.hold)
        view.click.view?.removeGestureRecognizer(view.click)
    }
}

final class KitHoldAnchorView: UIView {
    static let isMac = ProcessInfo.processInfo.isMacCatalystApp

    let hold = KitHoldRecognizer()
    let click = KitSecondaryClickRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        hold.anchor = self
        click.anchor = self
        click.isEnabled = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        hold.view?.removeGestureRecognizer(hold)
        click.view?.removeGestureRecognizer(click)
        window?.addGestureRecognizer(hold)
        window?.addGestureRecognizer(click)
    }
}

/// the hold of one view: only a touch inside it, on what it is drawn in, not on a sheet or menu over it; the
/// view's own taps and text selection wait for it to fail, as they did for the system's context menu
final class KitHoldRecognizer: UILongPressGestureRecognizer, UIGestureRecognizerDelegate {
    weak var anchor: UIView?
    var onHold: () -> Void = {}

    init() {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(changed))
        minimumPressDuration = SharedStyle.Motion.hold
        delegate = self
    }

    @objc private func changed() {
        if state == .began { onHold() }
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

    /// a button's tap or the text's selection inside the view, not a swipe or the list's scroll
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        !(other is KitHoldRecognizer) && !(other is UIPanGestureRecognizer)
            && other.view.map { view in container.map { view.isDescendant(of: $0) } == true } == true
    }
}

/// the right click (a two-finger click too) on one view; the view's own clicks never wait for it, and an inner view
/// with a hold menu of its own (a reaction) keeps its click
final class KitSecondaryClickRecognizer: UITapGestureRecognizer, UIGestureRecognizerDelegate {
    weak var anchor: UIView?
    var onClick: (CGPoint) -> Void = { _ in }

    init() {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(clicked))
        buttonMaskRequired = .secondary
        delegate = self
    }

    @objc private func clicked() {
        if state == .ended { onClick(location(in: nil)) }
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        event.buttonMask.contains(.secondary)
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let anchor, let window = anchor.window, let hit = touch.view, let container = anchor.kitDrawnIn else { return false }
        guard anchor.bounds.contains(touch.location(in: anchor)), anchor.isDescendant(of: hit) || hit.isDescendant(of: container) else {
            return false
        }
        let outer = anchor.convert(anchor.bounds, to: nil)
        let point = touch.location(in: nil)
        let inner = window.gestureRecognizers?.contains { other in
            guard let other = other as? KitHoldRecognizer, let theirs = other.anchor, theirs !== anchor, theirs.window === window else { return false }
            let rect = theirs.convert(theirs.bounds, to: nil)
            return rect != outer && outer.contains(rect) && rect.contains(point)
        }
        return inner != true
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
        true
    }
}

extension UIView {
    /// what a view laid under a SwiftUI view is drawn in: its list cell, else the view beside it
    var kitDrawnIn: UIView? {
        sequence(first: self, next: \.superview).first { $0 is UICollectionViewCell } ?? superview
    }
}
