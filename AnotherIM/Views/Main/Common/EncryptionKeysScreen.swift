import another_xmpp_swift
import SwiftUI

struct EncryptionKeysScreen: View {
    @Environment(\.router) var router

    let jid: String

    // TODO: - KEYS: Fix with real booleans
    @State private var isOn: Bool = true

    @State private var keys: [KeyInfo]?

    var body: some View {
        Form {
            Group {
                if let keys {
                    if !keys.isEmpty {
                        ForEach(keys, id: \.self) { keyInfo in
                            Section {
                                SharedInfoRow(
                                    title: L10n.EncryptionKeys.deviceId,
                                    value: "\(keyInfo.deviceId)"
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
                                        value: keyInfo.fingerprint.uppercased(),
                                        iconName: "ellipsis"
                                    )
                                }
                            }
                            .opacity(isOn ? 1 : 0.6)
                        }
                    } else {
                        Text(L10n.EncryptionKeys.noKeys)
                    }
                } else {
                    VStack {
                        ForEach(0 ..< 2, id: \.self) { _ in
                            Rectangle()
                                .fill(.quaternary)
                                .frame(height: 200)
                        }
                    }
                    .skeleton { jid.isEmpty || keys == nil }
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

            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(L10n.EncryptionKeys.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)

                    Text(jid)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            let stream = await appStore.stateStream()
            if !jid.isEmpty {
                await appStore.send(.keys(.getKeysInfo(jid: jid)))
            }
            for await state in stream {
                if state.keys.bareJid == jid, !jid.isEmpty {
                    if state.keys.keys != keys {
                        keys = state.keys.keys
                    }
                }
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
