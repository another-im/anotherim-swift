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
            background: background,
            showSeparator: showsSeparator,
            identityLeads: false,
            identityCentred: false,
            onSheet: false,
            leading: leading,
            identity: { SharedTopBarTitle(title: title, subtitle: subtitle, action: titleAction) },
            trailing: trailing,
            expandable: expandable,
            scrollGeometry: scrollGeometry
        ))
    }

    /// A bar whose middle is the caller's own view, set at the leading edge
    /// on the phone as in the wide window: a chat's picture, name and line
    /// (anotherim-js views/chat-view.ts `#header`, Signal's header), which
    /// a centred title would leave floating between the back button and
    /// the tools. `leads: false` centres it on the phone after all (a page
    /// pushed among the settings, `sharedPageBar`), `centred` in the wide
    /// window too (a modal's page). `onSheet` is a sheet's
    /// bar, which has no status bar over it: room over the row, clear of
    /// the sheet's rounded top, and the grabber in it.
    func sharedTopBar<Leading: View, Identity: View, Trailing: View, Expandable: View>(
        background: SharedTopBarBackground = .material(.ultraThinMaterial),
        showsSeparator: Bool = false,
        leads: Bool = true,
        centred: Bool = false,
        onSheet: Bool = false,
        @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
        @ViewBuilder identity: @escaping () -> Identity,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder expandable: @escaping (Binding<ScrollGeometry?>) -> Expandable = { _ in EmptyView() },
        scrollGeometry: Binding<ScrollGeometry?> = .constant(nil)
    ) -> some View {
        modifier(SharedTopBarModifier(
            background: background,
            showSeparator: showsSeparator,
            identityLeads: leads,
            identityCentred: centred,
            onSheet: onSheet,
            leading: leading,
            identity: identity,
            trailing: trailing,
            expandable: expandable,
            scrollGeometry: scrollGeometry
        ))
    }
}

// MARK: - Modifier
private struct SharedTopBarModifier<Leading: View, Identity: View, Trailing: View, Expandable: View>: ViewModifier {
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let identityLeads: Bool
    let identityCentred: Bool
    let onSheet: Bool
    let leading: () -> Leading
    let identity: () -> Identity
    let trailing: () -> Trailing
    let expandable: (Binding<ScrollGeometry?>) -> Expandable

    @Binding var scrollGeometry: ScrollGeometry?

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            // the hidden bar turned the system's swipe back off: it is put back
            .background(SharedBackSwipe())
            .safeAreaInset(edge: .top, spacing: 0) {
                SharedTopBarView(
                    background: background,
                    showSeparator: showSeparator,
                    identityLeads: identityLeads,
                    identityCentred: identityCentred,
                    onSheet: onSheet,
                    leading: leading,
                    identity: identity,
                    trailing: trailing,
                    expandable: expandable,
                    scrollGeometry: $scrollGeometry
                )
            }
    }
}

// MARK: - Top bar
private struct SharedTopBarView<Leading: View, Identity: View, Trailing: View, Expandable: View>: View {
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.listColumnBarBackground) private var listColumnBackground
    @Environment(\.sharedModal) private var modal
    @Environment(\.titlebarLift) private var titlebarLift
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let identityLeads: Bool
    let identityCentred: Bool
    let onSheet: Bool
    let leading: () -> Leading
    let identity: () -> Identity
    let trailing: () -> Trailing
    let expandable: (Binding<ScrollGeometry?>) -> Expandable

    @Binding var scrollGeometry: ScrollGeometry?

    var body: some View {
        VStack(spacing: 0) {
            SharedTopBarRowLayout(spacing: SharedStyle.Space.x4, titleLeads: !identityCentred && (isWideWindow || identityLeads)) {
                HStack(spacing: SharedStyle.Space.x4) {
                    leading()
                }

                identity()

                HStack(spacing: SharedStyle.Space.x4) {
                    trailing()
                }
            }
            .frame(height: isWideWindow ? SharedStyle.TopBar.wideHeight : SharedStyle.TopBar.height)
            // A row of fixed height: its text stops growing at the largest
            // non-accessibility size, as the system's bars do.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.top, onSheet ? SharedStyle.TopBar.sheetTopRoom : modal == nil ? -titlebarLift : 0)
            .padding(.bottom, isWideWindow ? 0 : SharedStyle.TopBar.barHeight - SharedStyle.TopBar.height)

            expandable($scrollGeometry)
        }
        .background {
            ((modal == nil ? listColumnBackground : nil) ?? background).view.ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .top) {
            // The system's grabber, drawn here: the router's sheet hides it.
            if onSheet {
                Capsule()
                    .fill(SharedStyle.Colors.Text.sub.opacity(0.5))
                    .frame(width: 36, height: 5)
                    .padding(.top, SharedStyle.Space.x6)
                    .accessibilityHidden(true)
            }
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
}

// MARK: - Title
/// The plain middle of a bar: a title and a line under it, centred on the
/// phone and where the bar is `centred`, at the leading edge in the wide window.
struct SharedTopBarTitle: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let title: String?
    let subtitle: String?
    var action: (() -> Void)?
    var centred = false

    var body: some View {
        VStack(alignment: isWideWindow && !centred ? .leading : .center, spacing: 0) {
            if let title {
                Text(title)
                    .font(isWideWindow ? SharedStyle.Fonts.callout.weight(.semibold) : SharedStyle.Fonts.screenTitle)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        action?()
                    }
            }

            if let subtitle {
                Text(subtitle)
                    .font(SharedStyle.Fonts.caption2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        action?()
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
    let image: Image
    let isEnabled: Bool
    let isOn: Bool
    let action: () -> Void

    /// `isOn` marks a switch that is on (the wide window's info panel
    /// open), as anotherim-js's pressed tool wears the accent.
    init(image: Image, isEnabled: Bool = true, isOn: Bool = false, action: @escaping () -> Void) {
        self.image = image
        self.isEnabled = isEnabled
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button {
            action()
        } label: {
            SharedTopBarButtonLabel(image: image, isOn: isOn)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A bar button's face, for a `Menu` to wear as well as a `Button`: on the
/// phone an accent glyph on a floating disc; in the wide window a bare
/// glyph in the line's dim colour, the accent once on, and a highlight
/// under the pointer -- anotherim-js's `.tool` (views/shared-styles.ts),
/// as a Mac's toolbar draws its items.
struct SharedTopBarButtonLabel: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let image: Image
    var isOn = false
    /// A tint of the glyph's own (the wide window's open padlock wears the warning).
    var tint: Color?

    var body: some View {
        image
            .font(SharedStyle.Fonts.glyph)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(glyphColor)
            .frame(
                width: SharedStyle.TopBar.actionsHeight,
                height: SharedStyle.TopBar.actionsHeight
            )
            .background {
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
            .contentShape(isWideWindow ? AnyShape(RoundedRectangle(cornerRadius: 8)) : AnyShape(Circle()))
            .hoverEffect(.highlight)
    }

    private var glyphColor: Color {
        if let tint { return tint }
        if isOn || !isWideWindow { return SharedStyle.Colors.Elements.active }
        return SharedStyle.Colors.Text.sub
    }
}

extension EnvironmentValues {
    /// The wide window's list column's ground, for the bars of the pages in
    /// it (`MainScreen`).
    @Entry var listColumnBarBackground: SharedTopBarBackground?
}

extension View {
    /// A page only ever presented over the window, a sheet or a cover: its
    /// bar is its own, not a pane's. The environment reaches a presentation
    /// from the page that opened it, so a sheet from the list column would
    /// take the column's ground, and on the Mac the lift to the title bar's
    /// line (`titlebarLift`), its row then drawn over the sheet's top edge
    /// or, in a cover, under the traffic lights. A modal's pages are told
    /// apart by `sharedModal` instead.
    func sharedTopBarOverWindow() -> some View {
        environment(\.listColumnBarBackground, nil)
            .environment(\.titlebarLift, 0)
    }
}
