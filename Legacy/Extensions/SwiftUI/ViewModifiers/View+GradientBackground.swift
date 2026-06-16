import SwiftUI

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

extension View {
    func gradientBackground() -> some View {
        modifier(
            GradientBackgroundView()
        )
    }
}
