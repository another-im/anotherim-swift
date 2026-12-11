import SwiftUI

/// A button that opens the own menu by itself (style guide 4в8), where the system would draw its `Menu`: the
/// button stays where it stood over a dimmed screen, the menu under it or over it, at the edge it is nearer to.
/// The menu is drawn over the whole window, so it works in a list's row and in a sheet alike.
struct KitMenuButton<Label: View>: View {
    let entries: () -> [KitMenuEntry]
    var identifier = "kit.menuButton"
    @ViewBuilder let label: () -> Label

    @State private var place = KitWindowFrame()
    @State private var shown: KitMenuShown?
    @State private var picked: (() -> Void)?

    var body: some View {
        Button {
            let shown = KitMenuShown(source: place.rect, entries: entries().map { $0.deferred { picked = $0 } })
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { self.shown = shown }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .background(KitWindowFrameProbe(frame: place))
        .fullScreenCover(item: $shown, onDismiss: runPicked) { shown in
            KitMenuButtonCover(source: shown.source, entries: shown.entries, label: label) {
                var plain = Transaction()
                plain.disablesAnimations = true
                withTransaction(plain) { self.shown = nil }
            }
            .presentationBackground(.clear)
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }

    private func runPicked() {
        let act = picked
        picked = nil
        // a turn later: an act that takes this view off the screen would leave the cover's window over the app
        DispatchQueue.main.async { act?() }
    }
}

/// the menu's cover: the button's picture where the button stands, and the own menu by it
private struct KitMenuButtonCover<Label: View>: View {
    let source: CGRect
    let entries: [KitMenuEntry]
    @ViewBuilder let label: () -> Label
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let space = geometry.frame(in: .global)
            KitLiftOverlay(
                source: source.offsetBy(dx: -space.minX, dy: -space.minY),
                trailing: KitMenuButtonSide.isTrailing(source, in: space),
                entries: entries,
                onDismiss: onDismiss
            ) {
                label()
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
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
    let entries: () -> [KitMenuEntry]

    @State private var place = KitWindowFrame()
    @State private var shown: KitMenuShown?
    @State private var picked: (() -> Void)?

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            content.contextMenu { KitSystemMenu(entries: entries()) }
        #else
            content
                .background(KitWindowFrameProbe(frame: place))
                .gesture(KitHoldGesture(onHold: open))
                .fullScreenCover(item: $shown, onDismiss: runPicked) { shown in
                    KitHoldMenuCover(source: shown.source, entries: shown.entries, lifted: lifted) {
                        var plain = Transaction()
                        plain.disablesAnimations = true
                        withTransaction(plain) { self.shown = nil }
                    }
                    .presentationBackground(.clear)
                }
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
        let shown = KitMenuShown(source: place.rect, entries: entries.map { $0.deferred { picked = $0 } })
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) { self.shown = shown }
    }

    private func runPicked() {
        let act = picked
        picked = nil
        // a turn later: an act that takes this view off the screen would leave the cover's window over the app
        DispatchQueue.main.async { act?() }
    }

    /// every line that acts, a submenu's too, for the accessibility actions
    static func leaves(_ entries: [KitMenuEntry]) -> [KitMenuItem] {
        entries.flatMap { entry -> [KitMenuItem] in
            guard case .item(let item) = entry, item.isEnabled else { return [] }
            return item.children.isEmpty ? (item.action == nil ? [] : [item]) : leaves(item.children)
        }
    }
}

/// one showing of a menu, read when it opens: where its view stands in the window and its lines. they go with the
/// cover's item, as a cover's closure can be one of a pass before the tap that still held the empty frame
private struct KitMenuShown: Identifiable {
    let id = UUID()
    let source: CGRect
    let entries: [KitMenuEntry]
}

/// the hold menu's cover: the view where it stands, its corners rounded as a lifted row's, and the own menu by it
private struct KitHoldMenuCover<Lifted: View>: View {
    let source: CGRect
    let entries: [KitMenuEntry]
    let lifted: Lifted
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let space = geometry.frame(in: .global)
            KitLiftOverlay(
                source: source.offsetBy(dx: -space.minX, dy: -space.minY),
                trailing: KitMenuButtonSide.isTrailing(source, in: space),
                entries: entries,
                onDismiss: onDismiss
            ) {
                lifted
                    .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
    }
}

/// a long press that cancels the touch under it, so a button held for its menu does not also act
private struct KitHoldGesture: UIGestureRecognizerRepresentable {
    let onHold: () -> Void

    func makeUIGestureRecognizer(context _: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = SharedStyle.Motion.hold
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context _: Context) {
        if recognizer.state == .began { onHold() }
    }
}

extension View {
    /// the own menu on a long press, the system's on the Mac's right click (`KitHoldMenu`)
    func kitHoldMenu(_ entries: @escaping () -> [KitMenuEntry]) -> some View {
        modifier(KitHoldMenu(lifted: self, entries: entries))
    }
}
