import SwiftUI

private struct LightShadowView: ViewModifier {
    func body(content: Content) -> some View {
        content
            .shadow(
                // color: Color.black.opacity(0.08),
                color: SharedStyle.Colors.Shape.black.opacity(0.08),
                radius: 12,
                x: 0,
                y: 4
            )
            .shadow(
                // color: Color.black.opacity(0.04),
                color: SharedStyle.Colors.Shape.black.opacity(0.04),
                radius: 4,
                x: 0,
                y: 2
            )
    }
}

extension View {
    func lightShadow() -> some View {
        modifier(LightShadowView())
    }
}
