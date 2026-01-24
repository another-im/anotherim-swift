import SwiftUI
import another_xmpp_swift

struct EncryptionKeysScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?

    // TODO: - KEYS: Fix with real booleans
    @State private var isOn: Bool = true

    var body: some View {
        Form {
            Group {
                ForEach(0 ..< 2, id: \.self) { _ in
                    Section {
                        SharedInfoRow(
                            title: L10n.EncryptionKeys.deviceId,
                            value: "12345"
                        ) {
                            SharedToggle(
                                isOn: $isOn
                            )
                        }

                        Menu {
                            Button(L10n.EncryptionKeys.Actions.copyKey, systemImage: "document.on.document") {
                                UIPasteboard.general.string = "copied"
                                router.showStatusToast(
                                    .normal(
                                        iconName: "document.on.document",
                                        title: L10n.EncryptionKeys.copied
                                    )
                                )
                            }

                            Button(L10n.EncryptionKeys.Actions.showQR, systemImage: "qrcode") {
                                router.showResizableSheet(
                                    sheetDetents: [.medium],
                                    selection: nil,
                                    showDragIndicator: true
                                ) { _ in
                                    ConversationDeviceQRCodeScreen()
                                }
                            }
                        } label: {
                            SharedInfoRow(
                                title: L10n.EncryptionKeys.key,
                                value: "952A9836 1687A2A3 C52E4FEC B1320975 BBAAB8CC 710B2CA7 DF51103B A86E5372",
                                iconName: "ellipsis"
                            )
                        }
                    }
                    .opacity(isOn ? 1 : 0.6)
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
                    Text(L10n.EncryptionKeys.title)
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
            }
        }
    }
}

private struct ConversationDeviceQRCodeScreen: View {
    @Environment(\.router) var router

    var body: some View {
        VStack {
            Text("not implemented")
        }
        .navigationBarBackButtonHidden()
    }
}
