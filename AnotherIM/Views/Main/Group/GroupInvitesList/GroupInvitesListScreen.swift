import SwiftUI

struct GroupInvitesListScreen: View {
    @Environment(\.router) var router

    var body: some View {
        List {
            ForEach(0..<5) { _ in
                GroupInviteItem()
            }
        }
        .background(Color.Material.Background.dark)
        .navigationTitle(L10n.Group.Invite.List.header)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    router.dismissScreen()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Elements.active)
                }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

private struct GroupInviteItem: View {
    @Environment(\.router) var router

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.defaultSpacing) {
            HStack(alignment: .center, spacing: UIConstants.defaultSpacing) {
                SharedAvatarView(
                    iconType: .charCircle("G"),
                    iconSize: .small
                )

                Text("Group Name")
                    .font(.title2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .multilineTextAlignment(.leading)
            }

            HStack(spacing: UIConstants.defaultSpacing) {
                Button {
                    router.showResizableSheet(
                        sheetDetents: [.fraction(1/2)],
                        selection: nil,
                        showDragIndicator: false
                    ) { _ in
                        GroupJoinSheet()
                    }
                } label: {
                    Text(L10n.Group.Invite.List.Invite.accept)
                        .font(.body2semibold)
                        .foregroundStyle(Color.Material.Text.primaryButton)
                        .padding(UIConstants.smallPadding)
                        .frame(maxWidth: .infinity)
                        .background {
                            RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                                .fill(Color.Material.Elements.active)
                        }
                }
                .buttonStyle(PressableButtonStyle())

                Button {
                    router.showAlert(
                        .confirmationDialog,
                        title: L10n.Global.sure,
                        subtitle: L10n.Group.Invite.List.Invite.Decline.confirmation
                    ) {
                        Button(role: .destructive) {
                            // decline
                        } label: {
                            Text(L10n.Group.Invite.List.Invite.decline)
                        }
                    }
                } label: {
                    Text(L10n.Group.Invite.List.Invite.decline)
                        .font(.body2semibold)
                        .foregroundStyle(Color.Rainbow.red800)
                        .padding(UIConstants.smallPadding)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PressableButtonStyle())
            }
            .aspectRatio(1, contentMode: .fill)
        }
        .padding(.horizontal, UIConstants.mediumPadding)
        .padding(.vertical, UIConstants.smallPadding)
    }
}
