import SwiftUI
import UIKit

/// The ground under a bar: the system's bar material, a plain colour, or nothing.
enum KitBarBackground {
    case bar
    case color(Color)
    case clear
}

extension View {
    /// The screen's own top bar in place of the navigation bar (style guide 4г, open: kept own until decided):
    /// a leading button, the title (at the leading edge or centred), trailing buttons, and a strip under it for
    /// banners (pins, a request, search). The row grows with the text up to `kitTextCap`, the strip all the way;
    /// `onHeight` hears
    /// the whole bar's, for a list drawn under it. The system's swipe back stays on, from anywhere (`KitBackSwipe`).
    func kitBar<Leading: View, Title: View, Trailing: View, Strip: View>(
        background: KitBarBackground = .bar,
        titleLeads: Bool = false,
        showsSeparator: Bool = true,
        @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
        @ViewBuilder title: @escaping () -> Title,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder strip: @escaping () -> Strip = { EmptyView() },
        onHeight: ((CGFloat) -> Void)? = nil
    ) -> some View {
        toolbar(.hidden, for: .navigationBar)
            .background { KitBackSwipe().frame(width: 0, height: 0) }
            .safeAreaInset(edge: .top, spacing: 0) {
                KitBarView(
                    background: background,
                    titleLeads: titleLeads,
                    showsSeparator: showsSeparator,
                    leading: leading,
                    title: title,
                    trailing: trailing,
                    strip: strip
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight?($0) }
            }
    }

    /// A bar with a plain title and an optional line under it.
    func kitBar<Leading: View, Trailing: View>(
        _ title: String,
        subtitle: String? = nil,
        background: KitBarBackground = .bar,
        showsSeparator: Bool = true,
        @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) -> some View {
        kitBar(
            background: background,
            showsSeparator: showsSeparator,
            leading: leading,
            title: { KitBarTitle(title: title, subtitle: subtitle) },
            trailing: trailing
        )
    }
}

struct KitBarView<Leading: View, Title: View, Trailing: View, Strip: View>: View {
    @Environment(\.displayScale) private var displayScale
    let background: KitBarBackground
    let titleLeads: Bool
    let showsSeparator: Bool
    let leading: () -> Leading
    let title: () -> Title
    let trailing: () -> Trailing
    let strip: () -> Strip

    var body: some View {
        VStack(spacing: 0) {
            KitBarLayout(titleLeads: titleLeads) {
                HStack(spacing: 0) { leading() }
                title()
                HStack(spacing: 0) { trailing() }
            }
            .padding(.horizontal, SharedStyle.Space.x4)
            .padding(.vertical, SharedStyle.Space.x2)
            .frame(minHeight: SharedStyle.Size.hitTarget + SharedStyle.Space.x4)
            .kitTextCap()
            strip()
        }
        .background(alignment: .bottom) {
            ground
                .overlay(alignment: .bottom) {
                    if showsSeparator {
                        Rectangle()
                            .fill(SharedStyle.Colors.Shape.separator)
                            .frame(height: SharedStyle.Size.hairline / displayScale)
                    }
                }
                .ignoresSafeArea(edges: .top)
        }
    }

    @ViewBuilder
    private var ground: some View {
        switch background {
        case .bar: Rectangle().fill(.bar)
        case .color(let color): color
        case .clear: Color.clear
        }
    }
}

/// The bar's row: the leading and trailing groups at their edges, the title centred over the whole width
/// while it fits between them, else between them; or at the leading edge after the leading group.
struct KitBarLayout: Layout {
    let titleLeads: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let sides = sideSizes(subviews)
        let natural = sides.leading.width + sides.trailing.width + subviews[1].sizeThatFits(.unspecified).width
        let width = proposal.width ?? natural
        let titleWidth = max(0, width - sides.leading.width - sides.trailing.width - SharedStyle.Space.x8 * 2)
        let titleSize = subviews[1].sizeThatFits(.init(width: titleWidth, height: nil))
        return CGSize(width: width, height: max(sides.leading.height, sides.trailing.height, titleSize.height))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard subviews.count == 3 else { return }
        let sides = sideSizes(subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .init(sides.leading))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .init(sides.trailing))

        let gap = SharedStyle.Space.x8
        let start = bounds.minX + sides.leading.width + (sides.leading.width > 0 ? gap : SharedStyle.Space.x12)
        let end = bounds.maxX - sides.trailing.width - (sides.trailing.width > 0 ? gap : SharedStyle.Space.x12)
        let room = max(0, end - start)
        let title = subviews[1].sizeThatFits(.init(width: room, height: bounds.height))
        let width = min(title.width, room)
        var x = start
        if !titleLeads {
            let centred = bounds.midX - width / 2
            x = min(max(centred, start), end - width)
        }
        subviews[1].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .init(width: width, height: title.height))
    }

    private func sideSizes(_ subviews: Subviews) -> (leading: CGSize, trailing: CGSize) {
        (subviews[0].sizeThatFits(.unspecified), subviews[2].sizeThatFits(.unspecified))
    }
}

/// A bar's title: one line, and a smaller line under it when there is one. A title that opens a menu has its
/// chevron right after the title's words, whatever the line under them.
struct KitBarTitle: View {
    let title: String
    var subtitle: String?
    var opensMenu = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: SharedStyle.Space.x6) {
                Text(title)
                    .font(SharedStyle.Fonts.screenTitle)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                if opensMenu {
                    Image(systemName: "chevron.down")
                        .font(SharedStyle.Fonts.caption.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .accessibilityHidden(true)
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A glyph button in a bar: a finger's square at the least, the glyph at the text size.
struct KitBarButton: View {
    let systemImage: String
    let label: String
    var tint: Color = SharedStyle.Colors.Elements.active
    var isOn = false
    /// a hold on it does something else already
    var hasHoldMenu = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KitBarGlyph(systemImage: systemImage, tint: tint, isOn: isOn)
        }
        .buttonStyle(.plain)
        .kitLargeContent(isOn: !hasHoldMenu) { Label(label, systemImage: systemImage) }
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The face of a bar button, for a `Menu`'s label too.
struct KitBarGlyph: View {
    let systemImage: String
    var tint: Color = SharedStyle.Colors.Elements.active
    var isOn = false

    var body: some View {
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.glyph)
            .foregroundStyle(tint)
            .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
            .background {
                if isOn {
                    Circle().fill(tint.opacity(0.12)).padding(SharedStyle.Space.x2)
                }
            }
            .contentShape(Rectangle())
    }
}

/// Back: the chevron alone, as the system's own bar has it once a title would not fit.
struct KitBackButton: View {
    let action: () -> Void

    var body: some View {
        KitBarButton(systemImage: "chevron.left", label: String(localized: "Kit.back", defaultValue: "Back"), action: action)
            .accessibilityIdentifier("kit.back")
    }
}

/// A word button in a bar: Cancel, Done, Save.
struct KitBarTextButton: View {
    let title: String
    var isProminent = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(isProminent ? SharedStyle.Fonts.body.weight(.semibold) : SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Elements.active.opacity(isEnabled ? 1 : SharedStyle.Dim.muted))
                .padding(.horizontal, SharedStyle.Space.x12)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .kitLargeContent { Text(title) }
        .disabled(!isEnabled)
    }
}

/// The system's swipe back, from the edge and, on iOS 26, from anywhere on a pushed screen: a hidden
/// navigation bar turns both off, so every screen with its own bar puts them back (style guide 4в).
struct KitBackSwipe: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_: Controller, context _: Context) {}

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            attach()
        }

        private func attach() {
            guard let navigationController else { return }
            navigationController.interactivePopGestureRecognizer?.delegate = KitBackSwipeDelegate.shared
            if #available(iOS 26.0, *) {
                navigationController.interactiveContentPopGestureRecognizer?.delegate = KitBackSwipeDelegate.shared
            }
        }
    }
}

private final class KitBackSwipeDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = KitBackSwipeDelegate()

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController = gestureRecognizer.view?.next as? UINavigationController else { return false }
        return navigationController.viewControllers.count > 1 && navigationController.transitionCoordinator == nil
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UISlider) && !Self.isOnPagesPastTheFirst(touch.view)
    }

    /// a paged section on its first page waits for back, so a swipe right there is back, not a bounce
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let pages = other.view as? UIScrollView, pages.isPagingEnabled, other === pages.panGestureRecognizer else { return false }
        return pages.contentOffset.x <= pages.adjustedContentInset.left + 1
    }

    private static func isOnPagesPastTheFirst(_ view: UIView?) -> Bool {
        var view = view
        while let current = view {
            if let pages = current as? UIScrollView, pages.isPagingEnabled,
               pages.contentSize.width > pages.bounds.width + 1,
               pages.contentOffset.x > pages.adjustedContentInset.left + 1 {
                return true
            }
            view = current.superview
        }
        return false
    }
}

/// The hairline over a bar at a screen's foot (a composer, a toolbar).
struct KitBarRule: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(height: SharedStyle.Size.hairline / displayScale)
    }
}
