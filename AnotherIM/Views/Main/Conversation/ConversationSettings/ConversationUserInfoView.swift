import another_xmpp_swift
import SwiftUI

struct ConversationUserInfoView: View {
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
                            // Task {
                            //     await appStore.send(.call(.prepareOutgoingCall(
                            //         conversation?.participantJid ?? "",
                            //         .audio,
                            //         conversation?.participantName
                            //     )))
                            // }
                            // router.showScreen(.push) { _ in
                            //    ActiveCallScreen(
                            //        callType: .init(direction: .outgoing, medium: .audio),
                            //        participant: conversation?.participantJid ?? ""
                            //    )
                            // }
                            if let conversation {
                                Task {
                                    if await CallPermissions.isMicrophoneGranted {
                                        await appStore.send(.call(.outgoing(.start(
                                            conversation.participantJid,
                                            .audio,
                                            conversation.participantName
                                        ))))
                                    } else {
                                        CallPermissions.showSettingsAlert(router: router, isVideo: false)
                                    }
                                }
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
                            // Task { await appStore.send(.call(.prepareOutgoingCall(
                            //     conversation?.participantJid ?? "",
                            //     .video,
                            //     conversation?.participantName
                            // ))) }
                            // router.showScreen(.push) { _ in
                            //    ActiveCallScreen(
                            //        callType: .init(direction: .outgoing, medium: .video),
                            //        participant: conversation?.participantJid ?? ""
                            //    )
                            // }

                            if let conversation {
                                Task {
                                    let micGranted = await CallPermissions.isMicrophoneGranted
                                    let camGranted = await CallPermissions.isCameraGranted
                                    if micGranted && camGranted {
                                        await appStore.send(.call(.outgoing(.start(
                                            conversation.participantJid,
                                            .video,
                                            conversation.participantName
                                        ))))
                                    } else {
                                        CallPermissions.showSettingsAlert(router: router, isVideo: true)
                                    }
                                }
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

    private func showSettingsAlert(isVideo: Bool) {
        print(isVideo)
        router.showAlert(
            .alert,
            title: "fofof",
            subtitle: "dsfsdfsdf"
        ) {
            Button(L10n.Global.confirm) {}
            Button(L10n.Global.confirm) {}
        }
    }
}
