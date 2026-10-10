import SwiftUI

/// A header tool as the web client draws them: the glyph alone, no disc,
/// at the web's 18px (the user: "icons should be smaller (like in chat)").
struct DesktopHeaderTool<Label: View>: View {
    static var size: CGFloat { SharedStyle.Platform.web(28) }

    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .font(.system(size: SharedStyle.Platform.web(18), weight: .regular))
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(width: Self.size, height: Self.size)
            .contentShape(Rectangle())
    }
}

/// SharedTopBarButton on a desk: anotherim-js's header tool (shared-styles.ts
/// `.tool`), the glyph alone in the dim ink, where the phone has a disc.
struct DesktopTopBarButton: View {
    let image: Image
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DesktopHeaderTool { image }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}
