import SwiftUI

struct CallUserView: View {
    let username: String
    let title: String

    @State private var isPulsing = false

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
                        .scaleEffect(isPulsing ? 1.3 : 1.0)
                        .opacity(isPulsing ? 0 : 0.6)

                    Circle()
                        .stroke(Color.Material.Text.main.opacity(0.3), lineWidth: 2)
                        .scaleEffect(isPulsing ? 1.15 : 1.0)
                        .opacity(isPulsing ? 0 : 0.6)
                }
                .onAppear {
                    withAnimation(
                        .easeInOut(duration: 1.5)
                        .repeatForever(autoreverses: false)
                    ) {
                        isPulsing = true
                    }
                }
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
    }
}
