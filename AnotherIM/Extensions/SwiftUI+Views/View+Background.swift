import SwiftUI

// MARK: - MAterial background
extension View {
    func materialBackground(cornerRadius: CGFloat = UIConstants.CornerRadius.medium) -> some View {
        modifier(
            MaterialBackgroundView(
                cornerRadius: cornerRadius
            )
        )
    }
}

private struct MaterialBackgroundView: ViewModifier {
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

// MARK: - Gradient background
extension View {
    func gradientBackground() -> some View {
        modifier(
            GradientBackgroundView()
        )
    }
}

private struct GradientBackgroundView: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { _ in
                    ZStack {
                        Color.Material.Chat.Background.base

                        ZStack {
                            RadialGradient(
                                colors: [
                                    Color.Material.Chat.Background.gradient1,
                                    Color.clear
                                ],
                                center: UnitPoint(x: 0.2, y: 0.15),
                                startRadius: 20,
                                endRadius: 350
                            )

                            RadialGradient(
                                colors: [
                                    Color.Material.Chat.Background.gradient2,
                                    Color.clear
                                ],
                                center: UnitPoint(x: 0.8, y: 0.2),
                                startRadius: 30,
                                endRadius: 380
                            )

                            RadialGradient(
                                colors: [
                                    Color.Material.Chat.Background.gradient3,
                                    Color.clear
                                ],
                                center: UnitPoint(x: 0.5, y: 0.5),
                                startRadius: 50,
                                endRadius: 320
                            )

                            RadialGradient(
                                colors: [
                                    Color.Material.Chat.Background.gradient4,
                                    Color.clear
                                ],
                                center: UnitPoint(x: 0.75, y: 0.85),
                                startRadius: 40,
                                endRadius: 400
                            )

                            RadialGradient(
                                colors: [
                                    Color.Material.Chat.Background.gradient5,
                                    Color.clear
                                ],
                                center: UnitPoint(x: 0.15, y: 0.8),
                                startRadius: 35,
                                endRadius: 360
                            )
                        }
                        .blur(radius: 80)

                        LinearGradient(
                            colors: [
                                Color.Material.Chat.Background.overlay,
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .center
                        )
                    }
                    .ignoresSafeArea()
                }
            }
    }
}
