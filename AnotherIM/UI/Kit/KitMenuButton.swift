import SwiftUI

/// A button that opens the own menu by itself (style guide 4в8), where the system would draw its `Menu`: the
/// button stays where it stood over a dimmed screen, the menu under it or over it, at the edge it is nearer to.
/// The menu is drawn over the whole window, so it works in a list's row and in a sheet alike.
struct KitMenuButton<Label: View>: View {
    let entries: () -> [KitMenuEntry]
    var identifier = "kit.menuButton"
    @ViewBuilder let label: () -> Label

    @State private var place = KitWindowFrame()
    @State private var cover = KitMenuCover()

    var body: some View {
        Button(action: open) {
            label()
        }
        .buttonStyle(.plain)
        .kitLargeContent(label)
        .background(KitWindowFrameProbe(frame: place))
        .onDisappear { cover.close() }
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }

    private func open() {
        var picked: (() -> Void)?
        let lines = entries().map { $0.deferred { picked = $0 } }
        let cover = cover
        let menu = KitMenuButtonCover(source: place.rect, isCapped: place.isCapped, entries: lines, label: label) { cover.close() }
        cover.open(menu, environment: place.environment, in: place.window) {
            Self.run(picked)
        }
    }

    /// a turn later: an act that takes this view off the screen would leave the cover over the app
    static func run(_ act: (() -> Void)?) {
        DispatchQueue.main.async { act?() }
    }
}

/// the menu's cover: the button's picture where the button stands, and the own menu by it
private struct KitMenuButtonCover<Label: View>: View {
    let source: CGRect
    let isCapped: Bool
    let entries: [KitMenuEntry]
    @ViewBuilder let label: () -> Label
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let space = geometry.frame(in: .global)
            KitLiftOverlay(
                source: source,
                trailing: KitMenuButtonSide.isTrailing(source, in: space),
                entries: entries,
                onDismiss: onDismiss
            ) {
                label()
                    .kitTextCap(isOn: isCapped)
                    .allowsHitTesting(false)
            }
        }
    }
}

enum KitMenuButtonSide {
    /// a button in the trailing half opens its menu from its trailing edge
    static func isTrailing(_ source: CGRect, in space: CGRect) -> Bool {
        source.midX > space.midX
    }
}

extension KitMenuEntry {
    /// the same line, its act (and its submenu's) handed to `keep` rather than run, so it runs once the menu's
    /// cover is gone and can present a sheet or an alert of its own
    func deferred(_ keep: @escaping (@escaping () -> Void) -> Void) -> KitMenuEntry {
        if case .custom(let id, let view) = self {
            return .custom(id, AnyView(view.environment(\.kitMenuLater, KitMenuLater(keep))))
        }
        guard case .item(var item) = self else { return self }
        item.children = item.children.map { $0.deferred(keep) }
        if let action = item.action {
            item.action = { keep(action) }
        }
        return .item(item)
    }
}

/// The own menu on a long press (style guide 4в8), where the system would draw its context menu: the view lifted
/// where it stands over the dimmed window, the menu by it. A right click on the Mac keeps the system's
/// menu with the same lines. No lines, no menu.
private struct KitHoldMenu<Lifted: View>: ViewModifier {
    let lifted: Lifted
    let staysPut: Bool
    let entries: () -> [KitMenuEntry]

    @State private var place = KitWindowFrame()
    @State private var cover = KitMenuCover()
    @State private var press: CGFloat = 1

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            // the anchor, holding nothing, tells a bubble's right click round it that this view keeps its own
            content.contextMenu { KitSystemMenu(entries: entries()) }
                .background(KitHoldAnchor(frame: place, isEnabled: false, onHold: {}).accessibilityHidden(true))
        #else
            content
                .kitHoldPress(press)
                // hidden: a label given to the held view would be the anchor's too, and said twice
                .background(
                    KitHoldAnchor(frame: place, onHold: open, onPress: { press = $0 ? KitHoldPress.scale(width: place.rect.width) : 1 })
                        .accessibilityHidden(true)
                )
                .onDisappear { cover.close() }
                .accessibilityActions {
                    ForEach(KitHoldMenu.leaves(entries())) { item in
                        Button(item.title) { item.action?() }
                    }
                }
        #endif
    }

    private func open() {
        let entries = entries()
        guard !entries.isEmpty else { return }
        var picked: (() -> Void)?
        let lines = entries.map { $0.deferred { picked = $0 } }
        let cover = cover
        let menu = KitHoldMenuCover(source: place.rect, isCapped: place.isCapped, staysPut: staysPut, entries: lines, lifted: lifted) { cover.close() }
        cover.open(menu, environment: place.environment, in: place.window) {
            KitMenuButton<EmptyView>.run(picked)
        }
    }

    /// every line that acts, a submenu's too, for the accessibility actions
    static func leaves(_ entries: [KitMenuEntry]) -> [KitMenuItem] {
        entries.flatMap { entry -> [KitMenuItem] in
            guard case .item(let item) = entry, item.isEnabled else { return [] }
            return item.children.isEmpty ? (item.action == nil ? [] : [item]) : leaves(item.children)
        }
    }
}

/// the hold menu's cover: the view where it stands, its corners rounded as a lifted row's, and the own menu by it
private struct KitHoldMenuCover<Lifted: View>: View {
    let source: CGRect
    let isCapped: Bool
    let staysPut: Bool
    let entries: [KitMenuEntry]
    let lifted: Lifted
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let space = geometry.frame(in: .global)
            KitLiftOverlay(
                source: source,
                trailing: KitMenuButtonSide.isTrailing(source, in: space),
                staysPut: staysPut,
                entries: entries,
                onDismiss: onDismiss
            ) {
                lifted
                    .kitTextCap(isOn: isCapped)
                    // a tab's count stands past its edge
                    .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous).inset(by: staysPut ? -SharedStyle.Fonts.element(SharedStyle.Size.hitTarget) : 0))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// the own menu on a long press, the system's on the Mac's right click (`KitHoldMenu`); a tab `staysPut` in its bar
    func kitHoldMenu(staysPut: Bool = false, _ entries: @escaping () -> [KitMenuEntry]) -> some View {
        modifier(KitHoldMenu(lifted: self, staysPut: staysPut, entries: entries))
    }
}
