import SwiftUI

struct CallUserView: View {
    let username: String
    let icon: Image
    let title: String

    var body: some View {
        VStack(spacing: 32) {
            SharedAvatarView(
                iconType: .charCircle(username),
                iconSize: .large
            )

            VStack(spacing: UIConstants.mediumSpacing) {
                Text(username)
                    .font(.head2semibold)
                    .foregroundStyle(Color.Material.Text.main)

                HStack(spacing: UIConstants.defaultSpacing) {
                    icon

                    Text(title)
                }
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)
            }
        }
    }
}
