import SwiftUI

// MARK: - MAterial background
extension View {
    func materialBackground(cornerRadius: CGFloat = SharedStyle.Radius.x24, shadow: SharedStyle.Shadow = .floating) -> some View {
        modifier(
            MaterialBackgroundView(
                cornerRadius: cornerRadius,
                shadow: shadow
            )
        )
    }
}

private struct MaterialBackgroundView: ViewModifier {
    let cornerRadius: CGFloat
    let shadow: SharedStyle.Shadow

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .background(
                        LinearGradient(
                            colors: [
                                SharedStyle.Colors.Background.light.opacity(0.4),
                                SharedStyle.Colors.Background.light.opacity(0.1),
                                .clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .stroke(SharedStyle.Colors.Shape.lightBorder.opacity(0.6), lineWidth: 1)
                    )
                    .shadow(shadow)
            }
    }
}

// MARK: - Chat background
extension View {
    /// The chat's ground: the accent's flat ground (`ChatBackground.base`) under a light wash from the top.
    /// Flat, as the accent presets have it, where five blurred radial gradients of one colour each cost a
    /// full-screen blur on every frame the list scrolled over them.
    func gradientBackground() -> some View {
        background {
            ZStack {
                SharedStyle.Colors.ChatBackground.base
                LinearGradient(
                    colors: [SharedStyle.Colors.ChatBackground.overlay, Color.clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
            .ignoresSafeArea()
        }
    }
}
