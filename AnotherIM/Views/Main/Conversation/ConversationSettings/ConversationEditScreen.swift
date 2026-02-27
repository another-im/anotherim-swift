import SwiftUI
import another_xmpp_swift

struct ConversationEditScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?
    @State private var currentAccountId: String?

    @FocusState private var focus: Field?
    @State private var nickname: String = ""

    @State private var encryptionEnabled: Bool = true

    enum Field {
        case nickname
    }

    var body: some View {
        Form {
            Group {
                Section {
                    SharedInputView(
                        header: L10n.Conversation.Edit.Nickname.header
                    ) {
                        UniversalInputCollection.TextField(
                            prompt: L10n.Conversation.Edit.Nickname.prompt,
                            text: $nickname,
                            focus: $focus,
                            fieldType: .nickname,
                            contentType: .username,
                            keyboardType: .default,
                            submitLabel: .done
                        ) {}
                    }
                }

                Section {
                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "key") },
                        title: L10n.Conversation.Edit.Encryption.header,
                        trailingItem: {
                            HStack(spacing: UIConstants.defaultSpacing) {
                                if !encryptionEnabled {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.body2semibold)
                                        .foregroundStyle(Color.Rainbow.red800)
                                }

                                SharedToggle(isOn: Binding(
                                    get: { encryptionEnabled },
                                    set: { newValue in
                                        if newValue == false {
                                            encryptionEnabled = true
                                            router.showAlert(
                                                .alert,
                                                title: L10n.Security.EncryptionEnabled.alert,
                                                subtitle: L10n.Conversation.Edit.Encryption.warning
                                            ) {
                                                Button(L10n.Global.cancel, role: .cancel) {}
                                                
                                                Button(L10n.Security.EncryptionEnabled.disable, role: .destructive) {
                                                    setEncryption(enabled: false)
                                                    router.showStatusToast(.warning(title: L10n.Conversation.Edit.Encryption.toast))
                                                }
                                            }
                                        } else {
                                            setEncryption(enabled: true)
                                        }
                                    }
                                ))
                            }
                        }
                    )
                } footer: {
                    Text(L10n.Security.EncryptionEnabled.footer)
                }

                Section {
                    SharedListAttributedRow(
                        iconName: "point.3.connected.trianglepath.dotted",
                        title: L10n.Conversation.Settings.Action.More.Omemo.title
                    ) {
                        router.showAlert(
                            .confirmationDialog,
                            title: L10n.Conversation.Settings.Action.More.Omemo.title,
                            subtitle: L10n.Conversation.Settings.Action.More.Omemo.question
                        ) {
                            Button(L10n.Global.confirm) {}

                            Button(L10n.Global.cancel, role: .cancel) {}
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "person.slash",
                        title: L10n.Conversation.Settings.Action.More.Remove.title,
                        role: .destructive
                    ) {
                        router.showAlert(
                            .confirmationDialog,
                            title: L10n.Conversation.Settings.Action.More.Remove.title,
                            subtitle: L10n.Conversation.Settings.Action.More.Remove.question
                        ) {
                            Button(L10n.Global.confirm) {
                                guard let currentAccountId, let conversation else { return }
                                Task.detached {
                                    await appStore.send(.roster(.removeContact(owner: currentAccountId, jid: conversation.participantJid)))
                                    await MainActor.run {
                                        router.showStatusToast(
                                            .normal(
                                                iconName: "person.slash.fill",
                                                title: L10n.Conversation.Settings.Action.More.Remove.confirmation
                                            )
                                        )
                                    }
                                }
                            }

                            Button(L10n.Global.cancel, role: .cancel) {}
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

            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(L10n.Conversation.Edit.header)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)

                    Text(conversation?.participantJid ?? "")
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                currentAccountId = state.accounts.list.first?.id

                if let currentAccountId, let jid = conversation?.participantJid {
                    let isUnsecured = UserData.Chats.List.unsecuredChats[currentAccountId]?.contains(jid) ?? false
                    encryptionEnabled = !isUnsecured
                } else {
                    encryptionEnabled = true
                }
            }
        }
    }

    private func setEncryption(enabled: Bool) {
        guard let accountId = currentAccountId, let conv = conversation else { return }

        var map = UserData.Chats.List.unsecuredChats
        var set = map[accountId] ?? []

        if enabled {
            set.remove(conv.participantJid)
        } else {
            set.insert(conv.participantJid)
        }

        map[accountId] = set
        UserData.Chats.List.unsecuredChats = map

        encryptionEnabled = enabled
    }
}
