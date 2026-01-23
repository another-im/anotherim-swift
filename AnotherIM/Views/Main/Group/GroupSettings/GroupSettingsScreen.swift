import SwiftUI
import another_xmpp_swift

struct GroupSettingsScreen: View {
    @Environment(\.router) var router

    var body: some View {
        Form {
            Group {
                // Main info
                Section {
                    GroupInfoView()
                }
                .listRowBackground(Color.clear)
                .containerRelativeFrame(.horizontal, alignment: .center)

                // Attachments and keys
                Section {
                    SharedListAttributedRow(
                        iconName: "photo.on.rectangle.angled",
                        title: L10n.Group.Settings.Attachments.button,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            ConversationAttachmentsScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "key",
                        title: L10n.Group.Settings.Encryption.button,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            ConversationEncryptionKeysScreen()
                        }
                    }
                }

                // Members
                Section(
                    header: Text(L10n.Group.Settings.Members.header)
                ) {
                    SharedListAttributedRow(
                        iconName: "person.2.badge.plus.fill",
                        title: L10n.Group.Settings.Members.invite,
                        actionIconType: .add
                    ) {
                        // invite
                    }
                    .padding(4)

                    // for each
                    GroupMemberView()
                }
            }
        }
        .background(Color.Material.Background.light)
        .navigationBarBackButtonHidden()
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left"),
            ) {
                router.dismissScreen()
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.Global.Action.manage) {
                    // manage screen
                }
                .foregroundStyle(Color.Material.Elements.active)
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct GroupInfoView: View {
    @Environment(\.router) var router

    @State private var notificationsIsMuted: Bool = false

    var body: some View {
        VStack(spacing: 30) {
            // User
            HStack {
                Spacer()

                VStack(spacing: UIConstants.defaultSpacing) {
                    SharedAvatarView(
                        iconType: .charCircle("G"),
                        iconSize: .large
                    )

                    VStack(spacing: 6) {
                        Text("Group Name")
                            .font(.head2semibold)
                            .foregroundStyle(Color.Material.Text.main)

                        Text(L10n.Group.Settings.Info.members(0))
                            .font(.body3)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }

                Spacer()
            }

            // Actions
            HStack(spacing: UIConstants.defaultSpacing) {
                Button {
                    notificationsIsMuted.toggle()
                } label: {
                    actionButton(
                        systemImage: notificationsIsMuted ? "bell.slash.fill" : "bell.fill",
                        label: notificationsIsMuted ?
                            L10n.Group.Settings.Actions.Notifications.unmute :
                            L10n.Group.Settings.Actions.Notifications.mute
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                // for members
                Button {
                    router.showAlert(
                        .confirmationDialog,
                        title: L10n.Global.sure,
                        subtitle: L10n.Group.Settings.Actions.Leave.confirm
                    ) {
                        Button(L10n.Global.confirm) {}

                        Button(L10n.Global.cancel, role: .cancel) {}
                    }
                } label: {
                    actionButton(
                        systemImage: "rectangle.portrait.and.arrow.right",
                        label: L10n.Group.Settings.Actions.Leave.button
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                // for moderators
                Menu {
                    Button {
                        // edit avatar
                    } label: {
                        Label(
                            L10n.Group.Settings.Actions.Edit.Options.avatar,
                            systemImage: "photo.fill"
                        )
                    }

                    Button {
                        // edit name
                    } label: {
                        Label(
                            L10n.Group.Settings.Actions.Edit.Options.name,
                            systemImage: "rectangle.and.pencil.and.ellipsis"
                        )
                    }
                } label: {
                    actionButton(
                        systemImage: "paintbrush.pointed.fill",
                        label: L10n.Group.Settings.Actions.Edit.button
                    )
                }

                Menu {
                    Button {
                        router.showAlert(
                            .confirmationDialog,
                            title: L10n.Conversation.Settings.Action.More.Clear.title,
                            subtitle: L10n.Conversation.Settings.Action.More.Clear.question
                        ) {
                            Button(L10n.Global.confirm) {}

                            Button(L10n.Global.cancel, role: .cancel) {}
                        }
                    } label: {
                        Label(
                            L10n.Group.Settings.Actions.More.Options.clear,
                            systemImage: "eraser.line.dashed"
                        )
                    }

                    Button(role: .destructive) {
                        // reset keys
                    } label: {
                        Label(
                            L10n.Group.Settings.Actions.More.Options.reset,
                            systemImage: "hand.raised"
                        )
                    }

                    Button(role: .destructive) {
                        // block group
                    } label: {
                        Label(
                            L10n.Group.Settings.Actions.More.Options.block,
                            systemImage: "hand.raised"
                        )
                    }
                } label: {
                    actionButton(
                        systemImage: "ellipsis",
                        label: L10n.Group.Settings.Actions.More.button
                    )
                }
            }
        }
    }

    private func actionButton(
        systemImage: String,
        label: String
    ) -> some View {
        VStack(spacing: UIConstants.mediumSpacing) {
            Image(systemName: systemImage)
                .font(.system(size: 20))
                .frame(width: 20, height: 20)

            Text(label)
                .font(.body4)
        }
        .foregroundStyle(Color.Material.Elements.active)
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(UIConstants.defaultCornerRadius)
    }
}
