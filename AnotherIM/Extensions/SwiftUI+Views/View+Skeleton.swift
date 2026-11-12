import SwiftUI

extension View {
    func skeleton(when: () -> Bool) -> some View {
        let isRedacted = when()
        return modifier(SkeletonModifier(isRedacted: isRedacted))
    }
}

struct SkeletonModifier: ViewModifier {
    var isRedacted: Bool

    @State private var isAnimating: Bool = false
    /// With Reduce Motion the placeholder stands still: no sweep.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .redacted(reason: isRedacted ? .placeholder : [])
            .overlay {
                if isRedacted {
                    GeometryReader {
                        let size = $0.size
                        let skeletonWidth = size.width / 2
                        let blurRadius = max(skeletonWidth / 2, 20)
                        let blurDiameter = blurRadius * 2
                        let minX = -(skeletonWidth + blurDiameter)
                        let maxX = size.width + skeletonWidth + blurDiameter

                        Rectangle()
                            .fill(SharedStyle.Colors.Shape.black)
                            .frame(width: skeletonWidth, height: size.height * 2)
                            .frame(height: size.height)
                            .blur(radius: blurRadius)
                            .rotationEffect(.degrees(5))
                            .offset(x: isAnimating ? maxX : minX)
                            .opacity(reduceMotion ? 0 : 1)
                    }
                    .blendMode(.softLight)
                    .overlay {
                        Rectangle() // this need for preventing tap gesture
                            .fill(SharedStyle.Colors.Shape.black.opacity(0.001))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .task {
                        guard !isAnimating, !reduceMotion else { return }
                        withAnimation(animation) {
                            isAnimating = true
                        }
                    }
                    .onDisappear {
                        isAnimating = false
                    }
                    .transaction {
                        if $0.animation != animation {
                            $0.animation = .none
                        }
                    }
                }
            }
    }

    private var animation: Animation {
        .easeInOut(duration: 1.5).repeatForever(autoreverses: false)
    }
}
