import SwiftUI

struct MaterialBackgroundView: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .background(
                        LinearGradient(
                            colors: [
                                Color.Material.Background.light.opacity(0.4),
                                Color.Material.Background.light.opacity(0.1),
                                .clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .stroke(Color.Material.Shape.lightBorder.opacity(0.6), lineWidth: 1)
                    )
                    .lightShadow()
            }
    }
}

extension View {
    func materialBackground(
        cornerRadius: CGFloat = UIConstants.mediumCornerRadius
    ) -> some View {
        modifier(
            MaterialBackgroundView(
                cornerRadius: cornerRadius
            )
        )
    }
}
