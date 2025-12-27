import SwiftUI
import another_xmpp_swift

struct GroupContactView: View {
    let contact: RosterItem

    var name: String {
        contact.name ?? contact.jid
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
        }
    }
}
