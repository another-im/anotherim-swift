import another_xmpp_swift
import SwiftUI

struct ConversationSettingsScreen: View {
    @Environment(\.router) var router

    @State private var conversationState: ConversationState?

    var body: some View {
        Form {
            Group {
                // Main info
                Section {
                    ConversationUserInfoView()
                }
                .listRowBackground(Color.clear)
                .containerRelativeFrame(.horizontal, alignment: .center)

                Section {
                    Menu {
                        Button(L10n.Conversation.Info.Jid.copy) {
                            UIPasteboard.general.string = conversationState?.dialogId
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
                            value: .init(conversationState?.dialogId ?? ""),
                            trailingIconName: "document.on.document"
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
                            AttachmentListScreen()
                        }
                    }
                }

                Section {
                    SharedListAttributedRow(
                        iconName: "key.shield",
                        title: L10n.EncryptionKeys.title,
                        actionIconType: .app
                    ) {
                        let jid = conversationState?.dialogId ?? ""
                        Task { await appStore.send(.keys(.getKeysInfo(jid: jid))) }
                        router.showScreen(.push) { _ in
                            EncryptionKeysScreen()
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
                image: Image(systemName: "chevron.left")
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
            // for await state in await appStore.stateStream() {
            //     conversation = state.conversation.current
            //     // TODO: - Fix when isSelected will work
            //     currentAccountId = state.accounts.list.first?.id
            // }
            for await state in await appStore.stateStream() {
                if conversationState != state.conversationState {
                    conversationState = state.conversationState
                }
            }
        }
    }
}
