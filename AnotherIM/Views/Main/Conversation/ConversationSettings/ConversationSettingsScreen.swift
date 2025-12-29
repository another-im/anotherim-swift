import SwiftUI
import another_xmpp_swift

struct ConversationSettingsScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?
    @State private var currentAccountId: String?

    var body: some View {
        Form {
            Group {
                // Main info
                Section {
                    ConversationUserInfoView(
                        conversation: $conversation,
                        currentAccountId: currentAccountId
                    )
                }
                .listRowBackground(Color.clear)
                .containerRelativeFrame(.horizontal, alignment: .center)

                Section {
                    Menu {
                        Button(L10n.Conversation.Info.Jid.copy) {
                            UIPasteboard.general.string = conversation?.participantJid
                            router.showStatusToast(
                                .normal(
                                    iconName: "document.on.document",
                                    title: L10n.Conversation.Info.Jid.confirmation
                                )
                            )
                        }
                    } label: {
                        SharedInfoRow(
                            title: L10n.Conversation.Info.Jid.title,
                            value: conversation?.participantJid ?? "",
                            iconName: "document.on.document"
                        )
                    }

                    SharedInfoRow(
                        title: L10n.Conversation.Info.status,
                        value: "Some status"
                    )
                }

                Section {
                    SharedListAttributedRow(
                        iconName: "photo.on.rectangle.angled",
                        title: L10n.Conversation.Attachments.button,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            ConversationAttachmentsScreen()
                        }
                    }
                }

                Section {
                    SharedListAttributedRow(
                        iconName: "key",
                        title: L10n.Conversation.Security.EncryptionKeys.title,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            ConversationEncryptionKeysScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "iphone",
                        title: L10n.Conversation.Security.Resources.button,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            ConversationResourcesScreen()
                        }
                    }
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
                Button(L10n.Global.edit) {
                    router.showScreen(.push) { _ in
                        ConversationEditScreen()
                    }
                }
                .foregroundStyle(Color.Material.Elements.active)
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                // TODO: - Fix when isSelected will work
                currentAccountId = state.accounts.list.first?.id
            }
        }
    }
}

private struct ConversationUserInfoView: View {
    @Environment(\.router) var router

    @Binding var conversation: Conversation?
    var currentAccountId: String?

    @State private var notificationsIsMuted: Bool = false

    var body: some View {
        VStack(spacing: 30) {
            // User
            HStack {
                Spacer()

                VStack(spacing: UIConstants.defaultSpacing) {
                    SharedAvatarView(
                        iconType: .charCircle(conversation?.participantJid ?? ""),
                        iconSize: .large
                    )

                    VStack(spacing: 6) {
                        Text(conversation?.participantName ?? conversation?.participantJid ?? "")
                            .font(.head2semibold)
                            .foregroundStyle(Color.Material.Text.main)

                        Text(L10n.Chat.Status.LastSeen.recently)
                            .font(.body3)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }

                Spacer()
            }

            // Actions
            HStack(spacing: UIConstants.defaultSpacing) {
                Button {
                    router.showAlert(
                        .confirmationDialog,
                        title: L10n.Global.sure,
                        subtitle: L10n.Conversation.Settings.Action.Call.question
                    ) {
                        Button(L10n.Global.confirm) {
                            router.showScreen(.push) { _ in
                                ActiveCallScreen(
                                    type: .audio
                                )
                            }
                        }

                        Button(L10n.Global.cancel, role: .cancel) {}
                    }
                } label: {
                    actionButton(
                        systemImage: "phone.fill",
                        label: L10n.Conversation.Settings.Action.Call.button
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Button {
                    router.showAlert(
                        .confirmationDialog,
                        title: L10n.Global.sure,
                        subtitle: L10n.Conversation.Settings.Action.Video.question
                    ) {
                        Button(L10n.Global.confirm) {
                            router.showScreen(.push) { _ in
                                ActiveCallScreen(
                                    type: .video
                                )
                            }
                        }

                        Button(L10n.Global.cancel, role: .cancel) {}
                    }
                } label: {
                    actionButton(
                        systemImage: "video.fill",
                        label: L10n.Conversation.Settings.Action.Video.button
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Button {
                    muteUser(!notificationsIsMuted)
                } label: {
                    actionButton(
                        systemImage: notificationsIsMuted ? "bell.slash.fill" : "bell.fill",
                        label: notificationsIsMuted ?
                            L10n.Conversation.Settings.Action.Notifications.unmute :
                            L10n.Conversation.Settings.Action.Notifications.mute
                    )
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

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
                            L10n.Conversation.Settings.Action.More.Clear.title,
                            systemImage: "eraser.line.dashed"
                        )
                    }

                    Button(role: .destructive) {
                        router.showAlert(
                            .confirmationDialog,
                            title: L10n.Conversation.Settings.Action.More.Block.title,
                            subtitle: L10n.Conversation.Settings.Action.More.Block.question
                        ) {
                            Button(L10n.Global.confirm) {}

                            Button(L10n.Global.cancel, role: .cancel) {}
                        }
                    } label: {
                        Label(
                            L10n.Conversation.Settings.Action.More.Block.title,
                            systemImage: "hand.raised"
                        )
                    }
                } label: {
                    actionButton(
                        systemImage: "ellipsis",
                        label: L10n.Conversation.Settings.Action.More.button
                    )
                }
            }
        }
        .task(id: conversation) {
            guard let accountId = currentAccountId, let jid = conversation?.participantJid
            else {
                notificationsIsMuted = false
                return
            }
            notificationsIsMuted = UserData.Chats.List.mutedChats[accountId]?.contains(jid) ?? false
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

    private func muteUser(_ mute: Bool) {
        guard let currentAccountId, let conversation else { return }
        var map = UserData.Chats.List.mutedChats
        var set = map[currentAccountId] ?? []

        if set.contains(conversation.participantJid) {
            set.remove(conversation.participantJid)
        } else {
            set.insert(conversation.participantJid)
        }

        map[currentAccountId] = set
        UserData.Chats.List.mutedChats = map

        notificationsIsMuted = mute
    }
}
