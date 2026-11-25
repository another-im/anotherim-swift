import SwiftUI
import UIKit

/// A chat list row dragged sideways shows its actions under it, as Mail and
/// Telegram do (the user, 2026-11-04: "swipe from right to the left should
/// close the chat just like telegram"). Dragged to the left it shows the
/// trailing actions (Close, then Mute), to the right the leading ones (Read
/// while there is something unread, then Pin). Let go past `fullFraction` of
/// the row's width the outermost action of that side runs (a full swipe);
/// let go past half the buttons the row stays open on them (tap one); short
/// of that it springs back. Only a close slides the row out; every other
/// action, and a close that asks first (a room we are in: "Leave and
/// close…"), springs the row back as it runs. A button that is a menu
/// (Mute's spans) is never run by a full swipe: it waits for its tap.
///
/// The drag is the swipe only when it is clearly horizontal once the finger
/// has moved (`axisRatio`, web's `swipeAxis`); one that starts vertical is
/// the list's scroll, a finger that rests is the row's long press (its
/// menu), and a tap still opens the chat. The list keeps one row open at a
/// time (`openEdge`, owned by the screen).
enum ChatListSwipe {
    /// Web's `CLOSE_FRACTION`: past this share of the row's width a release runs the outermost action.
    static let fullFraction: CGFloat = 0.38
    /// Web's `AXIS_RATIO`: the horizontal travel that makes a drag the swipe.
    static let axisRatio: CGFloat = 2
    /// The width of each button a released row stays open on.
    static let actionWidth: CGFloat = 76
    /// A release faster than this (points a second) opens or shuts the row whatever its travel.
    static let flingSpeed: CGFloat = 500

    /// with tabs to swipe, a row moves only from a quarter of the width at each side, the middle swipes the tabs.
    /// telegram's sixth (InteractiveTransitionGestureRecognizer `edgeWidth`) felt too narrow (the user, 2026-11-25)
    static func edgeWidth(_ width: CGFloat) -> CGFloat {
        width / 4
    }

    static func isAtEdge(_ x: CGFloat, width: CGFloat) -> Bool {
        width > 0 && (x < edgeWidth(width) || x > width - edgeWidth(width))
    }

    /// The side whose actions show: leading under a row dragged to the right.
    enum Edge: Equatable, Sendable {
        case leading
        case trailing
    }

    /// Which row of the list is open, and on which side.
    struct Open: Equatable, Sendable {
        let rowID: String
        let edge: Edge
    }
}

/// One button under a swiped row. `choices` makes it a menu (Mute's spans):
/// its tap opens them, and a full swipe never picks one.
struct ChatListSwipeAction: Identifiable {
    struct Choice: Identifiable {
        let id: String
        let title: String
        let action: () -> Void
    }

    let id: String
    let title: String
    let systemImage: String
    let tint: Color
    /// A full swipe or a tap slides the row out of the list before the action runs (a close).
    var removesRow = false
    var choices: [Choice] = []
    var action: () -> Void = {}
}

/// A row with its swipe: the row moves over the buttons of the side it is dragged to.
struct ChatListSwipeRow<Content: View>: View {
    /// Outermost first: `[0]` sits at the row's edge and is what a full swipe runs.
    let leading: [ChatListSwipeAction]
    let trailing: [ChatListSwipeAction]
    let openEdge: ChatListSwipe.Edge?
    /// tabs swipe across the list: a closed row moves only from the edges
    var edgesOnly = false
    let onOpenChange: (ChatListSwipe.Edge?) -> Void
    @ViewBuilder let content: Content

    /// The row's offset while a finger drags it; nil at rest.
    @State private var dragOffset: CGFloat?
    @State private var width: CGFloat = 0
    /// Slid out, waiting for the list to drop the row.
    @State private var isGone = false

    private func actions(_ edge: ChatListSwipe.Edge) -> [ChatListSwipeAction] {
        edge == .leading ? leading : trailing
    }

    private func revealWidth(_ edge: ChatListSwipe.Edge) -> CGFloat {
        CGFloat(actions(edge).count) * ChatListSwipe.actionWidth
    }

    /// The travel past which a release runs the outermost action: the share
    /// of the row, but always well beyond the open buttons, so a row resting
    /// open on two of them (152 points, more than 38 % of a phone's row) is
    /// not armed and a drag that only opens it does not run anything.
    private func fullTravel(_ edge: ChatListSwipe.Edge) -> CGFloat {
        max(ChatListSwipe.fullFraction * width, revealWidth(edge) + ChatListSwipe.actionWidth / 2)
    }

    /// Where the row sits when no finger is on it: open on one side, or home.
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

    /// The side showing at this offset.
    private var shownEdge: ChatListSwipe.Edge? {
        offset > 0 ? .leading : offset < 0 ? .trailing : nil
    }

    /// Dragged far enough that a release runs the outermost action.
    private var isArmed: Bool {
        guard width > 0, !isGone, let edge = shownEdge, let outermost = actions(edge).first, outermost.choices.isEmpty else {
            return false
        }
        return abs(offset) >= fullTravel(edge)
    }

    var body: some View {
        content
            .offset(x: offset)
            .background(alignment: offset > 0 ? .leading : .trailing) {
                if let edge = shownEdge {
                    buttons(edge)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(
                ChatListSwipeGesture(
                    hasLeading: !leading.isEmpty,
                    hasTrailing: !trailing.isEmpty,
                    isOpen: openEdge != nil,
                    edgesOnly: edgesOnly,
                    onBegan: began,
                    onChanged: changed,
                    onEnded: ended
                )
            )
            .sensoryFeedback(.impact(weight: .medium), trigger: isArmed) { _, armed in armed }
            .onChange(of: leading.isEmpty && trailing.isEmpty) { _, none in
                if none { dragOffset = nil }
            }
    }

    /// The buttons of one side, as wide together as the row has moved: they
    /// share the width, and once armed the outermost takes all of it.
    private func buttons(_ edge: ChatListSwipe.Edge) -> some View {
        let shown = actions(edge)
        let travel = abs(offset)
        let armed = isArmed
        // Laid out from left to right: the outermost at the row's own edge.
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
        .background(SharedStyle.Colors.Background.light)
        .clipped()
        .animation(.snappy(duration: 0.18), value: armed)
    }

    @ViewBuilder
    private func button(_ action: ChatListSwipeAction, edge: ChatListSwipe.Edge, armed: Bool) -> some View {
        let label = VStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: action.systemImage)
                .font(SharedStyle.Fonts.callout)
            Text(action.title)
                .font(SharedStyle.Fonts.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.white)
        .frame(width: ChatListSwipe.actionWidth)
        // Armed, the label stays by the row it is pulled from.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: armed ? (edge == .leading ? .trailing : .leading) : .center)
        // The app's rounded tiles in its own palette (the user: the
        // system's full-height blocks were not our style), on the row's
        // background.
        .background {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous)
                .fill(action.tint)
                .padding(SharedStyle.Space.x4)
        }
        .contentShape(Rectangle())

        // The buttons are for the eye and the finger; VoiceOver has the
        // same actions on the row (`accessibilityActions`).
        if action.choices.isEmpty {
            Button {
                tapped(action)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        } else {
            Menu {
                ForEach(action.choices) { choice in
                    Button(choice.title) {
                        withAnimation(settle) { onOpenChange(nil) }
                        choice.action()
                    }
                }
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
    }

    private var settle: Animation {
        .spring(response: 0.28, dampingFraction: 0.86)
    }

    private func began() {
        // Another row open shuts as this one starts to move.
        if openEdge == nil {
            withAnimation(settle) { onOpenChange(nil) }
        }
    }

    /// The offset a drag puts the row at: only toward a side that has buttons.
    private func clamped(_ translation: CGFloat) -> CGFloat {
        let low = trailing.isEmpty ? 0 : -width
        let high = leading.isEmpty ? 0 : width
        return max(low, min(high, restingOffset + translation))
    }

    private func changed(_ translation: CGFloat) {
        dragOffset = clamped(translation)
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat, _ cancelled: Bool) {
        let moved = clamped(translation)
        let edge: ChatListSwipe.Edge? = moved > 0 ? .leading : moved < 0 ? .trailing : nil
        if !cancelled, let edge, width > 0, abs(moved) >= fullTravel(edge),
           let outermost = actions(edge).first, outermost.choices.isEmpty
        {
            commit(outermost)
            return
        }
        // A fling decides open or shut; otherwise half the buttons do.
        let open: ChatListSwipe.Edge?
        if cancelled {
            open = openEdge
        } else if let edge, abs(velocity) > ChatListSwipe.flingSpeed {
            // Toward the side that shows opens it, back toward home shuts it.
            open = (velocity > 0) == (edge == .leading) ? edge : nil
        } else if let edge, abs(moved) >= revealWidth(edge) / 2 {
            open = edge
        } else {
            open = nil
        }
        withAnimation(settle) {
            dragOffset = nil
            onOpenChange(open)
        }
    }

    private func tapped(_ action: ChatListSwipeAction) {
        commit(action)
    }

    /// Run an action: a close slides the row out first, anything else springs it back.
    private func commit(_ action: ChatListSwipeAction) {
        guard action.removesRow else {
            withAnimation(settle) {
                dragOffset = nil
                onOpenChange(nil)
            }
            action.action()
            return
        }
        withAnimation(.easeOut(duration: 0.2)) {
            isGone = true
            dragOffset = nil
        } completion: {
            onOpenChange(nil)
            action.action()
            // Still here (the close did not take): back in its place.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                withAnimation(settle) { isGone = false }
            }
        }
    }
}

/// The row's horizontal pan (UIKit, as the message bubble's reply swipe):
/// it begins only when the movement is clearly horizontal toward a side
/// that has buttons (either way on an open row), and the list's scroll
/// waits for it to fail, so a vertical drag scrolls at once and a
/// horizontal one never scrolls.
private struct ChatListSwipeGesture: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
        var hasLeading: Bool
        var hasTrailing: Bool
        var isOpen: Bool
        var edgesOnly: Bool

        init(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter, hasLeading: Bool, hasTrailing: Bool, isOpen: Bool, edgesOnly: Bool) {
            self.converter = converter
            self.hasLeading = hasLeading
            self.hasTrailing = hasTrailing
            self.isOpen = isOpen
            self.edgesOnly = edgesOnly
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard hasLeading || hasTrailing else { return false }
            let translation = converter.localTranslation ?? .zero
            if edgesOnly, !isOpen, let view = recognizer.view {
                let start = recognizer.location(in: view).x - ((recognizer as? UIPanGestureRecognizer)?.translation(in: view).x ?? 0)
                guard ChatListSwipe.isAtEdge(start, width: view.bounds.width) else { return false }
            }
            let motion = translation == .zero ? (converter.localVelocity ?? .zero) : translation
            guard motion.x != 0, abs(motion.x) >= ChatListSwipe.axisRatio * abs(motion.y) else { return false }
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
        Coordinator(converter: converter, hasLeading: hasLeading, hasTrailing: hasTrailing, isOpen: isOpen, edgesOnly: edgesOnly)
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
