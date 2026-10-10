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

    @Environment(\.appLayout) private var layout
    @ObservedObject private var chrome = MacWindowChrome.shared
    /// Where this bar sits in the window, for the Mac's window buttons.
    @State private var frameInWindow: CGRect = .zero

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: SharedStyle.Spacing.small) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    leading()
                }
                .frame(maxWidth: hasTitle ? .infinity : nil, alignment: .leading)

                if hasTitle {
                    titleView
                        .frame(maxWidth: .infinity)
                } else {
                    Spacer(minLength: 0)
                }

                HStack(spacing: SharedStyle.Spacing.small) {
                    trailing()
                }
                .frame(maxWidth: hasTitle ? .infinity : nil, alignment: .trailing)
            }
            .frame(height: SharedStyle.TopBar.height)
            .padding(.horizontal, SharedStyle.TopBar.gutter)
            .padding(.leading, windowControlsRoom)
            // On a desk the row is the header, the web's 52px with no more under it.
            .padding(.bottom, layout == .desktop ? 0 : SharedStyle.Spacing.small)

            expandable($scrollGeometry)
        }
        // The bar takes the width it is given, never its content's: the
        // room for the window buttons below is worked out from where the
        // bar sits, and a bar sized by its content (the desktop list's,
        // wider than its column with that room in it) was centred, moved
        // by the room it made and hung the Mac app re-laying itself out
        // (2026-10-10, a sample of it at 100% CPU).
        .frame(maxWidth: .infinity)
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
        .onGeometryChange(for: CGRect.self) { proxy in
            // Whole points: a sub-point wobble is no reason to lay out again.
            proxy.frame(in: .global).integral
        } action: { frame in
            frameInWindow = frame
        }
    }

    /// Without a title the leading items keep to their content and the
    /// trailing ones go to the far end (the desktop chat list's header).
    private var hasTitle: Bool {
        title != nil || subtitle != nil
    }

    /// On the Mac, a bar whose start is under the floating window buttons
    /// (the window's top left; MacWindowChrome) begins after them; any
    /// other bar -- the chat pane's, a sheet's -- and every bar on iOS has
    /// `leadingInset` 0 or starts clear of them.
    private var windowControlsRoom: CGFloat {
        let inset = chrome.leadingInset
        guard inset > 0, frameInWindow.minY < chrome.rowHeight else { return 0 }
        return max(0, inset - frameInWindow.minX - SharedStyle.TopBar.gutter)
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

    @Environment(\.appLayout) private var layout

    var body: some View {
        switch layout {
        case .desktop:
            DesktopTopBarButton(image: image, isEnabled: isEnabled, action: action)

        case .mobile:
            mobileBody
        }
    }

    private var mobileBody: some View {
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
