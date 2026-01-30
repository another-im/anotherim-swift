import another_xmpp_swift
import SwiftUI

struct EncryptionKeysScreen: View {
    @Environment(\.router) var router

    @State private var jid: String = ""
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
                                    value: .init("\(keyInfo.deviceId)")
                                ) {
                                    if keyInfo.currentDevice {
                                        Image(systemName: "iphone.gen2")
                                            .foregroundStyle(Color.Material.Elements.active)
                                            .font(.system(size: 24, weight: .light))
                                            .symbolRenderingMode(.hierarchical)
                                    } else {
                                        SharedToggle(
                                            isOn: Binding(
                                                get: { keyInfo.trusted },
                                                set: { flag in
                                                    Task {
                                                        let new = KeyInfo(
                                                            jid: keyInfo.jid,
                                                            deviceId: keyInfo.deviceId,
                                                            fingerprint: keyInfo.fingerprint,
                                                            trusted: flag
                                                        )
                                                        await appStore.send(.keys(.setKeyTrust(new)))
                                                    }
                                                }
                                            )
                                        )
                                    }
                                }

                                Menu {
                                    Button(L10n.EncryptionKeys.Actions.copyKey, systemImage: "document.on.document") {
                                        UIPasteboard.general.string = keyInfo.fingerprint.uppercased()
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
                                        value: keyInfo.fingerprint.encryptionKeyString,
                                        iconName: "ellipsis"
                                    )
                                }
                            }
                            .opacity(keyInfo.trusted ? 1 : 0.6)
                        }
                    } else {
                        Text(L10n.EncryptionKeys.noKeys)
                            .font(.body1)
                            .frame(maxWidth: .infinity, alignment: .center)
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
                Task { await appStore.send(.keys(.clear)) }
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
            for await state in await appStore.stateStream() {
                if !state.keys.bareJid.isEmpty {
                    jid = state.keys.bareJid
                    if state.keys.keys != keys {
                        keys = state.keys.keys
                    }
                }
            }

            // let stream = await appStore.stateStream()
            // if !jid.isEmpty {
            //     await appStore.send(.keys(.getKeysInfo(jid: jid)))
            // }
            // for await state in stream {
            //     if state.keys.bareJid == jid, !jid.isEmpty {
            //         if state.keys.keys != keys {
            //             keys = state.keys.keys
            //         }
            //     }
            // }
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
