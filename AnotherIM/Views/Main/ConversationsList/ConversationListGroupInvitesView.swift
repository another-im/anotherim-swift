import SwiftUI

struct ConversationListGroupInvitesView: View {
    @Environment(\.router) var router

    @Binding var showGroupInvites: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.defaultSpacing) {
            Text(L10n.Group.Invite.NewInvites.title)
                .font(.body3semibold)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)

            Button {
                router.showScreen(.sheet) { _ in
                    GroupInvitesListScreen()
                }
            } label: {
                Text(L10n.Group.Invite.NewInvites.button)
            }
            .buttonStyle(MicroButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button {
                showGroupInvites.toggle()
            } label: {
                Image(systemName: "xmark")
                    .font(.title2semibold)
                    .foregroundStyle(Color.Material.Elements.active)
            }
        }
        .padding(.horizontal, UIConstants.defaultPadding)
        .padding(.vertical, UIConstants.mediumPadding)
        .materialBackground()
    }
}
