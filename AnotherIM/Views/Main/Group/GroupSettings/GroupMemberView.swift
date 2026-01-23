import SwiftUI
import another_xmpp_swift

struct GroupMemberView: View {
    var name: String {
        "example@another.im"
    }

    var body: some View {
        HStack(spacing: UIConstants.bigSpacing) {
            SharedAvatarView(
                iconType: .charCircle(name),
                iconSize: .small
            )

            Text(name)
                .font(.body2semibold)
                .foregroundStyle(Color.Material.Text.main)

            Spacer()

            Menu {
                Button {
                    // open chat
                } label: {
                    Label(
                        L10n.Group.Settings.Members.Action.privateChat,
                        systemImage: "bubble"
                    )
                }

                Button {
                    // open keys
                } label: {
                    Label(
                        L10n.Group.Settings.Members.Action.keys,
                        systemImage: "key.horizontal"
                    )
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.Material.Elements.active)
                    .font(.head2semibold)
                    .frame(width: 20, height: 20)
            }
        }
    }
}
