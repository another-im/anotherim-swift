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
    /// the press giving under the finger before the menu, and letting go
    var onPress: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> KitHoldAnchorView {
        let view = KitHoldAnchorView()
        update(view, context: context)
        return view
    }

    func updateUIView(_ view: KitHoldAnchorView, context: Context) {
        update(view, context: context)
    }

    private func update(_ view: KitHoldAnchorView, context: Context) {
        // read by name, or a new text size or scheme does not bring the view back here
        _ = (context.environment.dynamicTypeSize, context.environment.colorScheme)
        frame.place(view, environment: context.environment)
        view.hold.isEnabled = isEnabled && !KitHoldAnchorView.isMac
        view.hold.onHold = onHold
        view.hold.onPress = onPress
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
    var onPress: (Bool) -> Void = { _ in }
    /// the tick every hold menu gives as it opens
    private let tick = UIImpactFeedbackGenerator(style: .medium)
    private var pressTimer: Timer?
    private(set) var isTracking = false
    private(set) var isPressed = false

    init() {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(changed))
        minimumPressDuration = SharedStyle.Motion.hold
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard pressTimer == nil, state == .possible else { return }
        isTracking = true
        tick.prepare()
        let timer = Timer(timeInterval: SharedStyle.Motion.holdBegin, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginPress() }
        }
        pressTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func reset() {
        super.reset()
        isTracking = false
        endPress()
    }

    /// the view starts to give, unless a hold inside it has the finger: that one gives
    private func beginPress() {
        pressTimer = nil
        guard state == .possible, isTracking, !isPressed else { return }
        let inner = view?.gestureRecognizers?.contains { other in
            (other as? KitHoldRecognizer).map { $0 !== self && $0.isTracking && waits(for: $0) } == true
        }
        guard inner != true else { return }
        isPressed = true
        onPress(true)
    }

    private func endPress() {
        pressTimer?.invalidate()
        pressTimer = nil
        guard isPressed else { return }
        isPressed = false
        onPress(false)
    }

    /// the menu opens a turn of the run loop later: shown from inside the gesture's own callback it is drawn only
    /// once the finger lifts
    @objc private func changed() {
        guard state == .began else { return }
        tick.impactOccurred()
        endPress()
        let onHold = onHold
        DispatchQueue.main.async(execute: onHold)
    }

    private var container: UIView? {
        anchor?.kitDrawnIn
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let anchor, anchor.window != nil, let hit = touch.view, let container else { return false }
        guard anchor.bounds.contains(touch.location(in: anchor)) else { return false }
        if hit.isDescendant(of: container) { return true }
        // a bar floating over the list is found on what the list itself stands in
        return anchor.isDescendant(of: hit) && anchor.kitScrolledIn.map(hit.isDescendant(of:)) != false
    }

    /// a hold menu inside this one's view (a reaction under a bubble) opens rather than this one
    func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        (other as? KitHoldRecognizer).map { $0 !== self && waits(for: $0) } == true
    }

    /// the other's view lies inside this one's
    private func waits(for other: KitHoldRecognizer) -> Bool {
        guard let mine = anchor, let theirs = other.anchor else { return false }
        let outer = mine.convert(mine.bounds, to: nil)
        let inner = theirs.convert(theirs.bounds, to: nil)
        return outer != inner && outer.contains(inner)
    }

    /// a button's tap or the text's selection inside the view, not a swipe or the list's scroll; outside a list
    /// cell the taps are the hosting view's the anchor stands in, above what it is drawn in: a held button must
    /// not act as the finger lifts; over a cell a tap of the screen, which would put the keyboard away under the menu
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard !(other is KitHoldRecognizer), !(other is UIPanGestureRecognizer), let view = other.view, let container else { return false }
        if view.isDescendant(of: container) { return true }
        guard !(view is UIWindow), anchor?.isDescendant(of: view) == true else { return false }
        return container is UICollectionViewCell ? other is UITapGestureRecognizer : !(view is UIScrollView)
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

/// the view under a held finger gives before its menu opens: smaller by a fixed inset of its width, never under
/// 0.7; a transform of what is drawn already, nothing is laid out or drawn again
enum KitHoldPress {
    static let inset: CGFloat = 15
    static let least: CGFloat = 0.7

    static func scale(width: CGFloat) -> CGFloat {
        guard width > 0 else { return 1 }
        return max(least, (width - inset) / width)
    }
}

private struct KitHoldPressEffect: ViewModifier {
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .animation(scale < 1 ? .linear(duration: SharedStyle.Motion.holdPress) : .easeOut(duration: SharedStyle.Motion.holdPress), value: scale)
    }
}

extension View {
    /// laid inside the hold's anchor, so the anchor keeps the view's own place while the view gives
    func kitHoldPress(_ scale: CGFloat) -> some View {
        modifier(KitHoldPressEffect(scale: scale))
    }
}

extension UIView {
    /// what a view laid under a SwiftUI view is drawn in: its list cell, else the view beside it
    var kitDrawnIn: UIView? {
        sequence(first: self, next: \.superview).first { $0 is UICollectionViewCell } ?? superview
    }

    var kitScrolledIn: UIScrollView? {
        sequence(first: self, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first
    }
}
