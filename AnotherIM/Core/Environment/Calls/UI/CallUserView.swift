import SwiftUI

struct CallUserView: View {
    let username: String
    let title: String
    let isAnimating: Bool

    @State private var animate = false

    var body: some View {
        VStack(spacing: 32) {
            SharedAvatarView(
                iconType: .charCircle(username),
                iconSize: .large
            )
            .overlay {
                ZStack {
                    Circle()
                        .stroke(Color.Material.Text.main.opacity(0.3), lineWidth: 2)
                        .scaleEffect(animate ? 1.4 : 1.0)
                        .opacity(animate ? 0 : 0.6)

                    Circle()
                        .stroke(Color.Material.Text.main.opacity(0.3), lineWidth: 2)
                        .scaleEffect(animate ? 1.2 : 1.0)
                        .opacity(animate ? 0 : 0.6)
                }
                .animation(
                    .easeInOut(duration: 1.5)
                        .repeatForever(autoreverses: false),
                    value: animate
                )
            }

            VStack(spacing: UIConstants.mediumSpacing) {
                Text(username)
                    .font(.head2semibold)
                    .foregroundStyle(Color.Material.Text.main)

                Text(title)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)
            }
        }
        .onAppear {
            animate = isAnimating
        }
        .onChange(of: isAnimating) { _, newValue in
            animate = newValue
        }
    }
}
