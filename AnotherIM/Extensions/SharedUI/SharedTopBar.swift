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
            SharedTopBarRowLayout(spacing: SharedStyle.Spacing.small) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    leading()
                }

                titleView

                HStack(spacing: SharedStyle.Spacing.small) {
                    trailing()
                }
            }
            .frame(height: SharedStyle.TopBar.height)
            // A row of fixed height: its text stops growing at the largest
            // non-accessibility size, as the system's bars do.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.bottom, SharedStyle.TopBar.barHeight - SharedStyle.TopBar.height)

            expandable($scrollGeometry)
        }
        .background {
            background.view.ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            if showSeparator {
                Rectangle()
                    .fill(SharedStyle.Colors.Shape.separator)
                    .frame(height: 1)
            }
        }
    }

    private var titleView: some View {
        VStack(spacing: 0) {
            if let title {
                Text(title)
                    .font(SharedStyle.Fonts.title1)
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
/// cut to a few letters.
private struct SharedTopBarRowLayout: Layout {
    let spacing: CGFloat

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
        if wanted <= centredWidth {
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
                    Circle()
                        .fill(SharedStyle.Colors.Background.light)
                        .shadow(
                            color: .black.opacity(0.08),
                            radius: 10,
                            x: 0,
                            y: 4
                        )
                }
                .contentShape(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}
