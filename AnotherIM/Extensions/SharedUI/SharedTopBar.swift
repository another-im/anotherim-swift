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
        titleIcon: Image? = nil,
        titleIconAction: (() -> Void)? = nil,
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
            titleIcon: titleIcon,
            titleIconAction: titleIconAction,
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
    let titleIcon: Image?
    let titleIconAction: (() -> Void)?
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
                    titleIcon: titleIcon,
                    titleIconAction: titleIconAction,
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
    let titleIcon: Image?
    let titleIconAction: (() -> Void)?
    let titleAction: (() -> Void)?
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let leading: () -> Leading
    let trailing: () -> Trailing
    let expandable: (Binding<ScrollGeometry?>) -> Expandable

    @Binding var scrollGeometry: ScrollGeometry?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.Spacing.small) {
                HStack(spacing: UIConstants.Spacing.small) {
                    leading()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                titleView
                    .frame(maxWidth: .infinity)

                HStack(spacing: UIConstants.Spacing.small) {
                    trailing()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)

                //
            }
            .frame(height: UIConstants.TopBar.height)
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.bottom, UIConstants.Spacing.small)

            expandable($scrollGeometry)
        }
        .background {
            background.view.ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            if showSeparator {
                Rectangle()
                    .fill(Color.Material.Shape.separator)
                    .frame(height: 1)
            }
        }
    }

    private var titleView: some View {
        VStack(spacing: 0) {
            if let title {
                HStack(spacing: UIConstants.Spacing.small) {
                    titleIconView

                    Text(title)
                        .font(.title1)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            titleAction?()
                        }
                }
            }

            if let subtitle {
                Text(subtitle)
                    .font(.sub1)
                    .foregroundStyle(Color.Material.Text.sub)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        titleAction?()
                    }
            }
        }
    }

    @ViewBuilder
    private var titleIconView: some View {
        if let titleIcon {
            if let titleIconAction {
                Button(action: titleIconAction) {
                    titleIconLabel(titleIcon)
                }
                .buttonStyle(.plain)
            } else {
                titleIconLabel(titleIcon)
            }
        }
    }

    private func titleIconLabel(_ image: Image) -> some View {
        image
            .font(.sub1)
            .foregroundStyle(Color.Material.Text.main)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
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
                .font(.icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.Material.Elements.active)
                .frame(
                    width: UIConstants.TopBar.actionsHeight,
                    height: UIConstants.TopBar.actionsHeight
                )
                .background {
                    Circle()
                        .fill(Color.Material.Background.light)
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
