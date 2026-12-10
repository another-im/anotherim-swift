import SwiftUI

/// One line of the own menu: words, a glyph after them, a tick, red for a destructive act, or a submenu.
struct KitMenuItem: Identifiable {
    enum Role {
        case normal
        case destructive
    }

    let id: String
    var title: String
    var subtitle: String?
    var systemImage: String?
    var role: Role = .normal
    var isChecked = false
    var isEnabled = true
    /// a submenu, opened in the panel's place with a way back
    var children: [KitMenuEntry] = []
    var action: (() -> Void)?
}

enum KitMenuEntry: Identifiable {
    case item(KitMenuItem)
    case separator(String)
    /// words the menu only shows (`KitMenuNote`), the system menu's section heading
    case note(String, String)
    /// a line of the caller's own: the reactions over a message's menu
    case custom(String, AnyView)

    var id: String {
        switch self {
        case .item(let item): item.id
        case .separator(let id): "separator." + id
        case .note(let id, _): "note." + id
        case .custom(let id, _): "custom." + id
        }
    }
}

/// The own menu's panel, drawn as the system's context menu of iOS 27: 250 wide, rounded 32, rows of 42 with
/// the glyph after the words, glass on iOS 26 (style guide 4в8). A submenu takes the panel's place.
struct KitMenuPanel: View {
    let entries: [KitMenuEntry]
    var maxHeight: CGFloat = .infinity
    /// the panel's whole size, before `maxHeight` cuts it, for placing it
    var onNaturalSize: (CGSize) -> Void = { _ in }
    let onDismiss: () -> Void

    @State private var path: [KitMenuItem] = []
    @State private var contentHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var width = SharedStyle.Size.menuWidth

    var body: some View {
        let shown = path.last?.children ?? entries
        ScrollView {
            VStack(spacing: 0) {
                if let parent = path.last {
                    backRow(parent)
                    separator
                }
                ForEach(shown) { entry in
                    switch entry {
                    case .item(let item): row(item)
                    case .separator: separator
                    case .note(_, let text): KitMenuNote(text: text)
                    case .custom(_, let view): view
                    }
                }
            }
            .padding(.vertical, SharedStyle.Space.x8)
            .environment(\.kitMenuDismiss, KitMenuDismiss(onDismiss))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                contentHeight = height
                onNaturalSize(CGSize(width: panelWidth, height: height))
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: panelWidth, height: min(contentHeight, maxHeight))
        .kitGlass(in: RoundedRectangle(cornerRadius: SharedStyle.Radius.menu, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.menu, style: .continuous))
        .animation(SharedStyle.Motion.menu, value: path.count)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var panelWidth: CGFloat {
        min(width, SharedStyle.Size.menuWidth * 1.6)
    }

    private var separator: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(height: SharedStyle.Space.x6)
            .opacity(0.5)
            .accessibilityHidden(true)
    }

    private func row(_ item: KitMenuItem) -> some View {
        Button {
            if !item.children.isEmpty {
                path.append(item)
            } else {
                onDismiss()
                item.action?()
            }
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                if item.isChecked {
                    Image(systemName: "checkmark")
                        .font(SharedStyle.Fonts.body.weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title)
                        .font(SharedStyle.Fonts.body)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(SharedStyle.Fonts.footnote)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !item.children.isEmpty {
                    Image(systemName: "chevron.right")
                        .font(SharedStyle.Fonts.footnote.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else if let image = item.systemImage {
                    Image(systemName: image)
                        .font(SharedStyle.Fonts.body)
                        .frame(minWidth: SharedStyle.Space.x24)
                }
            }
            .foregroundStyle(item.role == .destructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x20)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitMenuRowStyle())
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : SharedStyle.Dim.muted)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(item.isChecked ? .isSelected : [])
        .accessibilityIdentifier("kit.menu." + item.id)
    }

    private func backRow(_ parent: KitMenuItem) -> some View {
        Button {
            path.removeLast()
        } label: {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: "chevron.left")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                Text(parent.title)
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x20)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitMenuRowStyle())
        .accessibilityLabel(String(localized: "Kit.back", defaultValue: "Back"))
    }
}

private struct KitMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color(.systemFill) : .clear)
    }
}

/// A line of words the menu only shows: why a send failed, a room's state.
struct KitMenuNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SharedStyle.Space.x20)
            .padding(.vertical, SharedStyle.Space.x8)
    }
}

/// What closes the menu a line is in: a custom line (the reactions) calls it after its own act.
struct KitMenuDismiss {
    private let action: () -> Void

    init(_ action: @escaping () -> Void = {}) {
        self.action = action
    }

    func callAsFunction() {
        action()
    }
}

extension EnvironmentValues {
    @Entry var kitMenuDismiss = KitMenuDismiss()
}

/// The same lines as the system's menu, for a right click on the mac and wherever the system draws the menu:
/// a submenu a `Menu`, a separator a `Divider`, a note a section's heading; a custom line has no system form and is
/// left out.
struct KitSystemMenu: View {
    let entries: [KitMenuEntry]

    var body: some View {
        ForEach(entries) { entry in
            switch entry {
            case .item(let item): Self.item(item)
            case .separator: Divider()
            case .note(_, let text): Section(text) {}
            case .custom: EmptyView()
            }
        }
    }

    private static func item(_ item: KitMenuItem) -> AnyView {
        if !item.children.isEmpty {
            return AnyView(Menu {
                KitSystemMenu(entries: item.children)
            } label: {
                label(item)
            })
        }
        return AnyView(Button(role: item.role == .destructive ? .destructive : nil) {
            item.action?()
        } label: {
            label(item)
        }
        .disabled(!item.isEnabled))
    }

    /// a second line of words is the system menu's subtitle
    @ViewBuilder
    private static func label(_ item: KitMenuItem) -> some View {
        let words = VStack {
            Text(item.title)
            if let subtitle = item.subtitle, !subtitle.isEmpty {
                Text(subtitle)
            }
        }
        if item.isChecked {
            Label { words } icon: { Image(systemName: "checkmark") }
        } else if let image = item.systemImage {
            Label { words } icon: { Image(systemName: image) }
        } else {
            words
        }
    }
}

/// Where a lifted row and its menu stand: the menu under the row while it fits, else over it, else the row
/// is moved up until the menu fits under it, the menu scrolling if even that is not room enough.
enum KitMenuPlacement {
    struct Result: Equatable {
        /// how far the lifted row moves up (negative) or down to make room
        var sourceShift: CGFloat
        var panelOrigin: CGPoint
        var panelMaxHeight: CGFloat
    }

    static func place(source: CGRect, panel: CGSize, in bounds: CGRect, trailing: Bool, gap: CGFloat = SharedStyle.Space.x8) -> Result {
        let x: CGFloat = {
            let wanted = trailing ? source.maxX - panel.width : source.minX
            return min(max(wanted, bounds.minX + gap), bounds.maxX - gap - panel.width)
        }()
        if source.maxY + gap + panel.height <= bounds.maxY {
            let shift = max(0, bounds.minY - source.minY)
            return Result(sourceShift: shift, panelOrigin: CGPoint(x: x, y: source.maxY + shift + gap), panelMaxHeight: panel.height)
        }
        if source.minY - gap - panel.height >= bounds.minY, source.maxY <= bounds.maxY {
            return Result(sourceShift: 0, panelOrigin: CGPoint(x: x, y: source.minY - gap - panel.height), panelMaxHeight: panel.height)
        }
        let height = min(source.height, max(0, bounds.height - panel.height - gap))
        let top = max(bounds.minY, bounds.maxY - panel.height - gap - height)
        let shift = top - source.minY
        let panelY = top + height + gap
        return Result(sourceShift: shift, panelOrigin: CGPoint(x: x, y: panelY), panelMaxHeight: max(SharedStyle.Size.menuRow * 3, bounds.maxY - panelY))
    }
}

/// A row lifted over a dimmed screen with the own menu by it (style guide 4в8): `lifted` is drawn at
/// `source`, a frame in this overlay's space; a tap on the ground closes it.
struct KitLiftOverlay<Lifted: View>: View {
    let source: CGRect
    var trailing = false
    let entries: [KitMenuEntry]
    let onDismiss: () -> Void
    @ViewBuilder let lifted: () -> Lifted

    @State private var panelSize: CGSize = .zero
    @State private var isShown = false

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let bounds = CGRect(
                x: insets.leading,
                y: insets.top + SharedStyle.Space.x8,
                width: max(0, geometry.size.width - insets.leading - insets.trailing),
                height: max(0, geometry.size.height - insets.top - insets.bottom - SharedStyle.Space.x16)
            )
            let place = KitMenuPlacement.place(source: source, panel: panelSize, in: bounds, trailing: trailing)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(isShown ? SharedStyle.Dim.menu : 0)
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityLabel(String(localized: "Kit.menu.close", defaultValue: "Close menu"))
                    .accessibilityAddTraits(.isButton)
                lifted()
                    .frame(width: source.width, height: source.height)
                    .offset(x: source.minX, y: source.minY + (isShown ? place.sourceShift : 0))
                    .allowsHitTesting(true)
                KitMenuPanel(entries: entries, maxHeight: place.panelMaxHeight, onNaturalSize: { panelSize = $0 }, onDismiss: close)
                    .scaleEffect(isShown ? 1 : 0.6, anchor: trailing ? .topTrailing : .topLeading)
                    .opacity(isShown && panelSize != .zero ? 1 : 0)
                    .offset(x: place.panelOrigin.x, y: place.panelOrigin.y)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(SharedStyle.Motion.menu) { isShown = true }
        }
        .accessibilityAction(.escape, close)
    }

    private func close() {
        withAnimation(SharedStyle.Motion.fade) { isShown = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            onDismiss()
        }
    }
}
