import SwiftUI
import core_types

struct GroupInvitesListScreen: View {
    @Environment(\.router) var router
    
    @State private var invites: [MUCInvitation] = []

    var body: some View {
        List {
            ForEach(invites, id: \.roomJid) { invite in
                GroupInviteItem(
                    invite: invite,
                    onAccept: { showAcceptSheet(for: invite) },
                    onDecline: { showDeclineConfirmation(for: invite) }
                )
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        showAcceptSheet(for: invite)
                    } label: {
                        Label(
                            L10n.Group.Invite.List.Action.accept,
                            systemImage: "checkmark.circle.fill"
                        )
                    }
                    .tint(Color.Rainbow.greenDark800)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        showDeclineConfirmation(for: invite)
                    } label: {
                        Label(
                            L10n.Group.Invite.List.Action.decline,
                            systemImage: "xmark.circle.fill"
                        )
                    }
                }
            }
            .listStyle(.plain)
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
        .task {
            for await state in await appStore.stateStream() {
                invites = state.receivedMucInvites
            }
        }
    }
    
    private func showAcceptSheet(for invite: MUCInvitation) {
        router.showResizableSheet(
            sheetDetents: [.fraction(0.5)],
            selection: nil,
            showDragIndicator: false
        ) { _ in
            GroupJoinSheet(invite: invite)
        }
    }
    
    private func showDeclineConfirmation(for invite: MUCInvitation) {
        router.showAlert(
            .confirmationDialog,
            title: L10n.Global.sure,
            subtitle: L10n.Group.Invite.List.Action.Decline.confirmation
        ) {
            Button(role: .destructive) {
                Task {
                    await appStore.send(.muc(.declineInvite(invitation: invite, reason: nil)))
                }
            } label: {
                Text(L10n.Group.Invite.List.Action.decline)
            }
        }
    }
}

private struct GroupInviteItem: View {
    let invite: MUCInvitation
    let onAccept: () -> Void
    let onDecline: () -> Void
    
    var body: some View {
        HStack(alignment: .center, spacing: UIConstants.defaultSpacing) {
            SharedAvatarView(
                iconType: .charCircle("G"),
                iconSize: .medium
            )
            
            VStack(alignment: .leading, spacing: UIConstants.smallSpacing) {
                Text(invite.roomJid)
                    .font(.title2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .multilineTextAlignment(.leading)
                
                Text(L10n.Group.Invite.List.Info.invitedBy(invite.from))
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
                HStack(spacing: UIConstants.defaultSpacing) {
                    Button(
                        action: onAccept,
                        label: {
                            Text(L10n.Group.Invite.List.Action.accept)
                                .font(.body2semibold)
                                .foregroundStyle(Color.Material.Text.primaryButton)
                                .padding(UIConstants.smallPadding)
                                .frame(maxWidth: .infinity)
                                .background {
                                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                                        .fill(Color.Material.Elements.active)
                                }
                        })
                    .buttonStyle(PressableButtonStyle())
                    
                    Button(
                        action: onDecline,
                        label: {
                            Text(L10n.Group.Invite.List.Action.decline)
                                .font(.body2semibold)
                                .foregroundStyle(Color.Rainbow.red800)
                                .padding(UIConstants.smallPadding)
                                .frame(maxWidth: .infinity)
                        }
                    )
                    .buttonStyle(PressableButtonStyle())
                }
            }
            .aspectRatio(1, contentMode: .fill)
            .padding(.horizontal, UIConstants.mediumPadding)
            .padding(.vertical, UIConstants.smallPadding)
        }
    }
}
