import SwiftUI

/// A button that opens the own menu by itself (style guide 4в8), where the system would draw its `Menu`: the
/// button stays where it stood over a dimmed screen, the menu under it or over it, at the edge it is nearer to.
/// The menu is drawn over the whole window, so it works in a list's row and in a sheet alike.
struct KitMenuButton<Label: View>: View {
    let entries: () -> [KitMenuEntry]
    @ViewBuilder let label: () -> Label

    @State private var frame: CGRect = .zero
    @State private var isOpen = false

    var body: some View {
        Button {
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { isOpen = true }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .fullScreenCover(isPresented: $isOpen) {
            KitMenuButtonCover(source: frame, entries: entries(), label: label) {
                var plain = Transaction()
                plain.disablesAnimations = true
                withTransaction(plain) { isOpen = false }
            }
            .presentationBackground(.clear)
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("kit.menuButton")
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
