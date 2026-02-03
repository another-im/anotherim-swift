import SwiftUI
import core_types

struct GroupInvitesListScreen: View {
    @Environment(\.router) var router
    
    @State private var invites: [MUCInvitation] = []

    var body: some View {
        List {
            ForEach(invites, id: \.roomJid) { invite in
                GroupInviteItem(invite: invite)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            router.showResizableSheet(
                                sheetDetents: [.fraction(1/2)],
                                selection: nil,
                                showDragIndicator: false
                            ) { _ in
                                GroupJoinSheet(invite: invite)
                            }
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
                            // decline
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
}

private struct GroupInviteItem: View {
    @Environment(\.router) var router
    
    @State var invite: MUCInvitation
    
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
                    Button {
                        router.showResizableSheet(
                            sheetDetents: [.fraction(1/2)],
                            selection: nil,
                            showDragIndicator: false
                        ) { _ in
                            GroupJoinSheet(invite: invite)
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
                                Task {
                                    await appStore.send(.muc(.declineInvite(invitation: invite, reason: nil)))
                                }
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
            }
            .aspectRatio(1, contentMode: .fill)
            .padding(.horizontal, UIConstants.mediumPadding)
            .padding(.vertical, UIConstants.smallPadding)
        }
    }
}
