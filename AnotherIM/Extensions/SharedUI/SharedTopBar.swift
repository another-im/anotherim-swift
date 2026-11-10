import SwiftUI

// MARK: - Top bar background type
enum SharedTopBarBackground {
    case clear
    case color(Color)
    case material(Material)

    @ViewBuilder var view: some View {
        switch self {
        case .clear:
            Color.clear

        case let .color(color):
            color

        case let .material(material):
            Rectangle().fill(material)
        }
    }
}

// MARK: - Extension
extension View {
    func sharedTopBar<Leading: View, Trailing: View, Expandable: View>(
        title: String? = nil,
        subtitle: String? = nil,
        titleAction: (() -> Void)? = nil,
        background: SharedTopBarBackground = .material(.ultraThinMaterial),
        showsSeparator: Bool = false,
        @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder expandable: @escaping (Binding<ScrollGeometry?>) -> Expandable = { _ in EmptyView() },
        scrollGeometry: Binding<ScrollGeometry?> = .constant(nil)
    ) -> some View {
        modifier(SharedTopBarModifier(
            title: title,
            subtitle: subtitle,
            titleAction: titleAction,
            background: background,
            showSeparator: showsSeparator,
            leading: leading,
            trailing: trailing,
            expandable: expandable,
            scrollGeometry: scrollGeometry
        ))
    }
}

// MARK: - Modifier
private struct SharedTopBarModifier<Leading: View, Trailing: View, Expandable: View>: ViewModifier {
    let title: String?
    let subtitle: String?
    let titleAction: (() -> Void)?
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let leading: () -> Leading
    let trailing: () -> Trailing
    let expandable: (Binding<ScrollGeometry?>) -> Expandable

    @Binding var scrollGeometry: ScrollGeometry?

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                SharedTopBarView(
                    title: title,
                    subtitle: subtitle,
                    titleAction: titleAction,
                    background: background,
                    showSeparator: showSeparator,
                    leading: leading,
                    trailing: trailing,
                    expandable: expandable,
                    scrollGeometry: $scrollGeometry
                )
            }
    }
}

// MARK: - Top bar
private struct SharedTopBarView<Leading: View, Trailing: View, Expandable: View>: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let title: String?
    let subtitle: String?
    let titleAction: (() -> Void)?
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let leading: () -> Leading
    let trailing: () -> Trailing
    let expandable: (Binding<ScrollGeometry?>) -> Expandable

    @Binding var scrollGeometry: ScrollGeometry?

    var body: some View {
        VStack(spacing: 0) {
            SharedTopBarRowLayout(spacing: SharedStyle.Spacing.small, titleLeads: isWideWindow) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    leading()
                }

                titleView

                HStack(spacing: SharedStyle.Spacing.small) {
                    trailing()
                }
            }
            .frame(height: isWideWindow ? SharedStyle.TopBar.wideHeight : SharedStyle.TopBar.height)
            // A row of fixed height: its text stops growing at the largest
            // non-accessibility size, as the system's bars do.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.bottom, isWideWindow ? 0 : SharedStyle.TopBar.barHeight - SharedStyle.TopBar.height)

            expandable($scrollGeometry)
        }
        .background {
            background.view.ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            // The wide window's panes are ruled off, as Telegram for macOS's are.
            if showSeparator || isWideWindow {
                Rectangle()
                    .fill(SharedStyle.Colors.Shape.separator)
                    .frame(height: 1)
            }
        }
    }

    private var titleView: some View {
        VStack(alignment: isWideWindow ? .leading : .center, spacing: 0) {
            if let title {
                Text(title)
                    .font(isWideWindow ? SharedStyle.Fonts.title2semibold : SharedStyle.Fonts.title1)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        titleAction?()
                    }
            }

            if let subtitle {
                Text(subtitle)
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        titleAction?()
                    }
            }
        }
    }
}

// MARK: - Row layout
/// Leading actions, title, trailing actions: the title is centred on the
/// bar while it fits between the wider side and its mirror; a longer one
/// (a chat's name beside three buttons) takes all the room between the two
/// sides instead, as the system's navigation bar does, rather than being
/// cut to a few letters. In the wide window the title always takes that
/// room, from its leading edge, as Telegram for macOS sets a chat's name.
private struct SharedTopBarRowLayout: Layout {
    let spacing: CGFloat
    var titleLeads = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.width ?? 0, height: proposal.height ?? height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard subviews.count == 3 else { return }
        let leading = subviews[0], title = subviews[1], trailing = subviews[2]
        let leadingWidth = leading.sizeThatFits(.unspecified).width
        let trailingWidth = trailing.sizeThatFits(.unspecified).width
        let side = max(leadingWidth, trailingWidth)
        let sideSpacing = side > 0 ? spacing : 0
        let centredWidth = max(0, bounds.width - 2 * (side + sideSpacing))
        let wanted = title.sizeThatFits(.unspecified).width
        leading.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: leadingWidth, height: bounds.height)
        )
        trailing.place(
            at: CGPoint(x: bounds.maxX, y: bounds.midY),
            anchor: .trailing,
            proposal: ProposedViewSize(width: trailingWidth, height: bounds.height)
        )
        if titleLeads {
            let start = bounds.minX + leadingWidth + (leadingWidth > 0 ? spacing : 0)
            let end = bounds.maxX - trailingWidth - (trailingWidth > 0 ? spacing : 0)
            title.place(
                at: CGPoint(x: start, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: max(0, end - start), height: bounds.height)
            )
        } else if wanted <= centredWidth {
            title.place(
                at: CGPoint(x: bounds.midX, y: bounds.midY),
                anchor: .center,
                proposal: ProposedViewSize(width: centredWidth, height: bounds.height)
            )
        } else {
            let start = bounds.minX + leadingWidth + (leadingWidth > 0 ? spacing : 0)
            let end = bounds.maxX - trailingWidth - (trailingWidth > 0 ? spacing : 0)
            let gap = max(0, end - start)
            title.place(
                at: CGPoint(x: start + gap / 2, y: bounds.midY),
                anchor: .center,
                proposal: ProposedViewSize(width: gap, height: bounds.height)
            )
        }
    }
}

// MARK: - Top bar button
struct SharedTopBarButton: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let image: Image
    let isEnabled: Bool
    let action: () -> Void

    init(image: Image, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.image = image
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button {
            action()
        } label: {
            image
                .font(SharedStyle.Fonts.icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(
                    width: SharedStyle.TopBar.actionsHeight,
                    height: SharedStyle.TopBar.actionsHeight
                )
                .background {
                    // The wide window's buttons are bare glyphs, as a Mac's toolbar draws them.
                    if !isWideWindow {
                        Circle()
                            .fill(SharedStyle.Colors.Background.light)
                            .shadow(
                                color: .black.opacity(0.08),
                                radius: 10,
                                x: 0,
                                y: 4
                            )
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}
