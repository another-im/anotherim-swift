import SwiftUI

struct GroupInvitesListScreen: View {
    @Environment(\.router) var router

    var body: some View {
        List {
            ForEach(0..<5) { _ in
                GroupInviteItem()
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            router.showResizableSheet(
                                sheetDetents: [.fraction(1/2)],
                                selection: nil,
                                showDragIndicator: false
                            ) { _ in
                                GroupJoinSheet()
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
    }
}

private struct GroupInviteItem: View {
    @Environment(\.router) var router

    var body: some View {
        HStack(alignment: .center, spacing: UIConstants.defaultSpacing) {
            SharedAvatarView(
                iconType: .charCircle("G"),
                iconSize: .medium
            )

            VStack(alignment: .leading, spacing: UIConstants.smallSpacing) {
                Text("Group Name")
                    .font(.title2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .multilineTextAlignment(.leading)

                Text(L10n.Group.Invite.List.Info.invitedBy("testman@another.im"))
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .padding(.horizontal, UIConstants.mediumPadding)
        .padding(.vertical, UIConstants.smallPadding)
    }
}
