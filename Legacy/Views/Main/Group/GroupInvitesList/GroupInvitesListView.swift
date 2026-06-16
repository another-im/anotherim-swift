import SwiftUI
import core_types

struct GroupInvitesListView: View {
    @Environment(\.router) var router
    @State private var pendingAcceptedRoomJid: String?
    
    let invites: [MUCInvitation]
    let onAcceptedInviteAction: (String) -> Void

    var body: some View {
        Group {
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
        }
    }
    
    private func showAcceptSheet(for invite: MUCInvitation) {
        pendingAcceptedRoomJid = nil
        
        router.showResizableSheet(
            sheetDetents: [.fraction(0.5)],
            selection: nil,
            showDragIndicator: false,
            onDismiss: {
                guard let roomJid = pendingAcceptedRoomJid else { return }
                pendingAcceptedRoomJid = nil
                onAcceptedInviteAction(roomJid)
            },
            destination: { _ in
                GroupJoinSheet(
                    invite: invite,
                    onJoinSucceeded: { roomJid in
                        pendingAcceptedRoomJid = roomJid
                    }
                )
            }
        )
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
        HStack(alignment: .top, spacing: UIConstants.defaultSpacing) {
            SharedAvatarView(
                iconType: .charCircle("G"),
                iconSize: .medium
            )

            VStack(spacing: UIConstants.defaultSpacing) {
                VStack(alignment: .leading, spacing: UIConstants.smallSpacing) {
                    Text(invite.roomJid)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)

                    Text(L10n.Group.Invite.List.Info.invitedBy(invite.from))
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.sub)
                        .multilineTextAlignment(.leading)
                }

                HStack(spacing: UIConstants.defaultSpacing) {
                    Button {
                        onAccept()
                    } label: {
                        actionButtonLabel(
                            title: L10n.Group.Invite.List.Action.accept,
                            iconName: "checkmark.circle.fill",
                            iconColor: Color.Rainbow.greenLight800
                        )
                    }
                    .buttonStyle(PressableButtonStyle())

                    Button {
                        onDecline()
                    } label: {
                        actionButtonLabel(
                            title: L10n.Group.Invite.List.Action.decline,
                            iconName: "xmark.circle.fill",
                            iconColor: Color.Rainbow.red800
                        )
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
        }
    }

    private func actionButtonLabel(
        title: String,
        iconName: String,
        iconColor: Color
    ) -> some View {
        HStack(spacing: UIConstants.mediumSpacing) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)

            Text(title)
                .foregroundStyle(Color.Material.Text.main)
        }
        .font(.body2semibold)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background {
            Capsule()
                .fill(Color.Material.Background.light)
                .stroke(Color.Material.Shape.lightBorder, lineWidth: 1)
        }
        .contentShape(Capsule())
    }
}
