import SwiftUI
import UIKit

/// A list's row dragged sideways shows its actions under it, as Mail and Telegram do. Let go past
/// `fullFraction` of the row's width the outermost action of that side runs (a full swipe); past half the
/// buttons the row stays open on them; short of that it springs back. Only an action that `removesRow`
/// slides the row out. A button with choices is a menu and never runs by a full swipe.
///
/// The drag is the swipe only when clearly horizontal (`axisRatio`); a vertical one is the list's scroll, a
/// resting finger the row's long press. The list keeps one row open at a time (`KitSwipe.Open`, the screen's).
enum KitSwipe {
    /// past this share of the row's width a release runs the outermost action
    static let fullFraction: CGFloat = 0.38
    /// the horizontal travel over the vertical that makes a drag the swipe
    static let axisRatio: CGFloat = 2
    /// a release faster than this (points a second) opens or shuts the row whatever its travel
    static let flingSpeed: CGFloat = 500
    static let settle = Animation.spring(response: 0.28, dampingFraction: 0.86)

    enum Edge: Equatable, Sendable {
        case leading
        case trailing
    }

    /// which row of a list is open, and on which side
    struct Open: Equatable, Sendable {
        let rowID: String
        let edge: Edge
    }
}

extension EnvironmentValues {
    /// pages swipe across the list: a closed row moves only from the edges (`KitSwipe.edgeShare`), and no row
    /// is drawn again when it flips
    @Entry var kitSwipeEdgesOnly = false
}

/// One button under a swiped row; `choices` make it a menu.
struct KitSwipeAction: Identifiable {
    struct Choice: Identifiable {
        let id: String
        let title: String
        let action: () -> Void
    }

    let id: String
    let title: String
    let systemImage: String
    let tint: Color
    /// a full swipe or a tap slides the row out of the list before the action runs (a close)
    var removesRow = false
    var choices: [Choice] = []
    var action: () -> Void = {}
}

/// not drawn from
private final class Measured {
    var width: CGFloat = 0
}

/// A row with its swipe: the row moves over the buttons of the side it is dragged to. The buttons are for the
/// eye and the finger; the row gives VoiceOver the same acts itself.
struct KitSwipeRow<Content: View>: View {
    /// outermost first: `[0]` sits at the row's edge and is what a full swipe runs
    let leading: [KitSwipeAction]
    let trailing: [KitSwipeAction]
    let openEdge: KitSwipe.Edge?
    @Environment(\.kitSwipeEdgesOnly) private var edgesOnly
    let onOpenChange: (KitSwipe.Edge?) -> Void
    @ViewBuilder let content: Content

    @State private var dragOffset: CGFloat?
    /// the row's as it moves; one at rest is not drawn again for another width (`measured`)
    @State private var width: CGFloat = 0
    @State private var measured = Measured()
    @State private var isGone = false

    var body: some View {
        content
            .offset(x: offset)
            .background(alignment: offset > 0 ? .leading : .trailing) {
                if let edge = shownEdge {
                    buttons(edge)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
                measured.width = $0
                if openEdge != nil { width = $0 }
            }
            .gesture(
                KitSwipeGesture(
                    hasLeading: !leading.isEmpty,
                    hasTrailing: !trailing.isEmpty,
                    isOpen: openEdge != nil,
                    edgesOnly: edgesOnly,
                    onBegan: began,
                    onChanged: { dragOffset = clamped($0) },
                    onEnded: ended
                )
            )
            .sensoryFeedback(.impact(weight: .medium), trigger: isArmed) { _, armed in armed }
            .onChange(of: leading.isEmpty && trailing.isEmpty) { _, none in
                if none { dragOffset = nil }
            }
    }

    private func actions(_ edge: KitSwipe.Edge) -> [KitSwipeAction] {
        edge == .leading ? leading : trailing
    }

    private func revealWidth(_ edge: KitSwipe.Edge) -> CGFloat {
        CGFloat(actions(edge).count) * buttonWidth
    }

    private var buttonWidth: CGFloat {
        min(SharedStyle.scaled(SharedStyle.Size.swipeAction, relativeTo: .caption2), max(width, 1) / 4)
    }

    /// well beyond the open buttons, so a drag that only opens the row never runs anything
    private func fullTravel(_ edge: KitSwipe.Edge) -> CGFloat {
        max(KitSwipe.fullFraction * width, revealWidth(edge) + buttonWidth / 2)
    }

    private var restingOffset: CGFloat {
        if isGone { return -width }
        switch openEdge {
        case .leading where !leading.isEmpty: return revealWidth(.leading)
        case .trailing where !trailing.isEmpty: return -revealWidth(.trailing)
        default: return 0
        }
    }

    private var offset: CGFloat {
        dragOffset ?? restingOffset
    }

    private var shownEdge: KitSwipe.Edge? {
        offset > 0 ? .leading : offset < 0 ? .trailing : nil
    }

    private var isArmed: Bool {
        guard width > 0, !isGone, let edge = shownEdge, let outermost = actions(edge).first, outermost.choices.isEmpty else {
            return false
        }
        return abs(offset) >= fullTravel(edge)
    }

    /// as wide together as the row has moved; once armed the outermost takes all of it
    private func buttons(_ edge: KitSwipe.Edge) -> some View {
        let shown = actions(edge)
        let travel = abs(offset)
        let armed = isArmed
        let ordered = edge == .leading ? shown : shown.reversed()
        return HStack(spacing: 0) {
            ForEach(ordered) { action in
                let isOutermost = action.id == shown.first?.id
                let share = armed ? (isOutermost ? travel : 0) : travel / CGFloat(max(shown.count, 1))
                button(action, edge: edge, armed: armed && isOutermost)
                    .frame(width: share)
                    .clipped()
            }
        }
        .frame(width: travel, alignment: edge == .leading ? .leading : .trailing)
        .clipped()
        .animation(.snappy(duration: SharedStyle.Motion.standard), value: armed)
    }

    @ViewBuilder
    private func button(_ action: KitSwipeAction, edge: KitSwipe.Edge, armed: Bool) -> some View {
        let label = VStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: action.systemImage)
                .font(SharedStyle.Fonts.callout)
            Text(action.title)
                .font(SharedStyle.Fonts.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.white)
        .frame(width: buttonWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: armed ? (edge == .leading ? .trailing : .leading) : .center)
        .background {
            RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous)
                .fill(action.tint)
                .padding(SharedStyle.Space.x4)
        }
        .contentShape(Rectangle())

        if action.choices.isEmpty {
            Button {
                commit(action)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        } else {
            KitMenuButton(entries: {
                action.choices.map { choice in
                    .item(KitMenuItem(id: choice.id, title: choice.title) {
                        withAnimation(KitSwipe.settle) { onOpenChange(nil) }
                        choice.action()
                    })
                }
            }, label: {
                label
            })
            .accessibilityHidden(true)
        }
    }

    private func began() {
        width = measured.width
        if openEdge == nil {
            withAnimation(KitSwipe.settle) { onOpenChange(nil) }
        }
    }

    private func clamped(_ translation: CGFloat) -> CGFloat {
        let low = trailing.isEmpty ? 0 : -width
        let high = leading.isEmpty ? 0 : width
        return max(low, min(high, restingOffset + translation))
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat, _ cancelled: Bool) {
        let moved = clamped(translation)
        let edge: KitSwipe.Edge? = moved > 0 ? .leading : moved < 0 ? .trailing : nil
        if !cancelled, let edge, width > 0, abs(moved) >= fullTravel(edge),
           let outermost = actions(edge).first, outermost.choices.isEmpty
        {
            commit(outermost)
            return
        }
        let open: KitSwipe.Edge?
        if cancelled {
            open = openEdge
        } else if let edge, abs(velocity) > KitSwipe.flingSpeed {
            open = (velocity > 0) == (edge == .leading) ? edge : nil
        } else if let edge, abs(moved) >= revealWidth(edge) / 2 {
            open = edge
        } else {
            open = nil
        }
        withAnimation(KitSwipe.settle) {
            dragOffset = nil
            onOpenChange(open)
        }
    }

    private func commit(_ action: KitSwipeAction) {
        guard action.removesRow else {
            withAnimation(KitSwipe.settle) {
                dragOffset = nil
                onOpenChange(nil)
            }
            action.action()
            return
        }
        withAnimation(.easeOut(duration: SharedStyle.Motion.standard)) {
            isGone = true
            dragOffset = nil
        } completion: {
            onOpenChange(nil)
            action.action()
            // still here: the act did not take, the row comes back
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                withAnimation(KitSwipe.settle) { isGone = false }
            }
        }
    }
}

/// The row's horizontal pan: it begins only when clearly horizontal toward a side with buttons (either way on
/// an open row), and the list's scroll waits for it to fail.
private struct KitSwipeGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
        var hasLeading: Bool
        var hasTrailing: Bool
        var isOpen: Bool
        var edgesOnly = false

        init(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter, hasLeading: Bool, hasTrailing: Bool, isOpen: Bool) {
            self.converter = converter
            self.hasLeading = hasLeading
            self.hasTrailing = hasTrailing
            self.isOpen = isOpen
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard hasLeading || hasTrailing else { return false }
            let translation = converter.localTranslation ?? .zero
            let motion = translation == .zero ? (converter.localVelocity ?? .zero) : translation
            guard motion.x != 0, abs(motion.x) >= KitSwipe.axisRatio * abs(motion.y) else { return false }
            if edgesOnly, !isOpen, !SharedStyle.isMac, let view = recognizer.view {
                let start = recognizer.location(in: view).x - translation.x
                guard KitSwipe.isAtEdge(start, width: view.bounds.width) else { return false }
            }
            return isOpen || (motion.x < 0 ? hasTrailing : hasLeading)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }

    let hasLeading: Bool
    let hasTrailing: Bool
    let isOpen: Bool
    let edgesOnly: Bool
    let onBegan: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (_ translation: CGFloat, _ velocity: CGFloat, _ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        let coordinator = Coordinator(converter: converter, hasLeading: hasLeading, hasTrailing: hasTrailing, isOpen: isOpen)
        coordinator.edgesOnly = edgesOnly
        return coordinator
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.hasLeading = hasLeading
        context.coordinator.hasTrailing = hasTrailing
        context.coordinator.isOpen = isOpen
        context.coordinator.edgesOnly = edgesOnly
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = context.converter.localTranslation?.x ?? 0
        switch recognizer.state {
        case .began:
            onBegan()
            onChanged(translation)

        case .changed:
            onChanged(translation)

        case .ended:
            onEnded(translation, context.converter.localVelocity?.x ?? 0, false)

        case .cancelled, .failed:
            onEnded(translation, 0, true)

        default:
            break
        }
    }
}
