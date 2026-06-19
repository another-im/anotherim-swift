import SwiftUI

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

enum SharedTopBarPullTarget {
    case none
    case search
    case actions
}

struct SharedTopBarSearch {
    let text: Binding<String>
    let placeholder: String
    let cancelTitle: String

    init(
        text: Binding<String>,
        placeholder: String,
        cancelTitle: String = L10n.Global.cancel
    ) {
        self.text = text
        self.placeholder = placeholder
        self.cancelTitle = cancelTitle
    }
}

extension View {
    func sharedTopBar<Leading: View, Trailing: View, Actions: View>(
        title: String? = nil,
        subtitle: String? = nil,
        background: SharedTopBarBackground = .material(.ultraThin),
        showsSeparator: Bool = true,
        search: SharedTopBarSearch? = nil,
        searchPresented: Binding<Bool> = .constant(false),
        actionsPresented: Binding<Bool> = .constant(false),
        pullTarget: SharedTopBarPullTarget = .none,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        modifier(
            SharedTopBarModifier(
                title: title,
                subtitle: subtitle,
                background: background,
                showSeparator: showsSeparator,
                search: search,
                searchPresented: searchPresented,
                actionsPresented: actionsPresented,
                pullTarget: pullTarget,
                leading: leading,
                trailing: trailing,
                actions: actions
            )
        )
    }
}

private struct SharedTopBarModifier<Leading: View, Trailing: View, Actions: View>: ViewModifier {
    let title: String?
    let subtitle: String?
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let search: SharedTopBarSearch?
    @Binding var searchPresented: Bool
    @Binding var actionsPresented: Bool
    let pullTarget: SharedTopBarPullTarget
    let leading: () -> Leading
    let trailing: () -> Trailing
    let actions: () -> Actions

    @State private var pullProgress: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { _, overscroll in
                pullProgress = min(overscroll / UIConstants.TopBar.searchPullDistance, 1)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SharedTopBarView(
                    title: title,
                    subtitle: subtitle,
                    background: background,
                    showSeparator: showSeparator,
                    search: search,
                    searchProgress: searchProgress,
                    actionsProgress: actionsProgress,
                    searchPresented: $searchPresented,
                    actionsPresented: $actionsPresented,
                    leading: leading,
                    trailing: trailing,
                    actions: actions
                )
            }
            .animation(.snappy(duration: 0.18), value: searchPresented)
            .animation(.snappy(duration: 0.18), value: actionsPresented)
            .animation(.snappy(duration: 0.18), value: pullProgress)
    }

    private var searchProgress: CGFloat {
        if searchPresented {
            return 1
        }

        return pullTarget == .search ? pullProgress : 0
    }

    private var actionsProgress: CGFloat {
        if actionsPresented {
            return 1
        }

        return pullTarget == .actions ? pullProgress : 0
    }
}

private struct SharedTopBarView<Leading: View, Trailing: View, Actions: View>: View {
    let title: String?
    let subtitle: String?
    let background: SharedTopBarBackground
    let showSeparator: Bool
    let search: SharedTopBarSearch?
    let searchProgress: CGFloat
    let actionsProgress: CGFloat
    @Binding var searchPresented: Bool
    @Binding var actionsPresented: Bool
    let leading: () -> Leading
    let trailing: () -> Trailing
    let actions: () -> Actions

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
            }
            .frame(height: UIConstants.TopBar.height)
            .padding(.horizontal, UIConstants.Padding.default)

            if let search {
                SharedTopBarSearchView(
                    search: search,
                    isPresented: $searchPresented
                )
                .frame(height: UIConstants.TopBar.searchHeight * searchProgress, alignment: .top)
                .clipped()
            }

            actions()
                .frame(height: UIConstants.TopBar.actionsHeight * actionsProgress, alignment: .top)
                .clipped()
        }
        .background(background.view)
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
                Text(title)
                    .font(.body2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .lineLimit(1)
            }

            if let subtitle {
                Text(subtitle)
                    .font(.sub1)
                    .foregroundStyle(Color.Material.Text.sub)
                    .lineLimit(1)
            }
        }
    }
}

private struct SharedTopBarSearchView: View {
    let search: SharedTopBarSearch
    @Binding var isPresented: Bool

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: UIConstants.Spacing.small) {
            HStack(spacing: UIConstants.Spacing.small) {
                Image(systemName: "magnifyingglass")
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)

                TextField(search.placeholder, text: search.text)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isFocused)

                if !search.text.wrappedValue.isEmpty {
                    Button {
                        search.text.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body2)
                            .foregroundStyle(Color.Material.Elements.inactive)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, UIConstants.Padding.medium)
            .frame(height: UIConstants.TopBar.searchHeight)
            .background(Color.Material.Background.light)
            .clipShape(RoundedRectangle(cornerRadius: UIConstants.CornerRadius.default, style: .continuous))

            if isFocused {
                Button(search.cancelTitle) {
                    search.text.wrappedValue = ""
                    isFocused = false
                    isPresented = false
                }
                .font(.body2)
                .foregroundStyle(Color.Material.Elements.active)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.bottom, UIConstants.Padding.small)
        .onChange(of: isPresented) { _, value in
            isFocused = value
        }
    }
}

struct SharedTopBarButton: View {
    let image: Image
    let isEnabled: Bool
    let action: () -> Void

    init(
        image: Image,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.image = image
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button {
            action()
        } label: {
            image
                .font(.head2semibold)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.Material.Elements.active)
                .frame(
                    width: UIConstants.TopBar.actionsHeight,
                    height: UIConstants.TopBar.actionsHeight
                )
                .background {
                    Circle()
                        .fill(Color.Material.Shape.white)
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
        .lightShadow()
        .opacity(isEnabled ? 1 : 0.4)
    }
}
