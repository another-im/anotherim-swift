import SwiftUI

struct SecuritySettingsScreen: View {
    @Environment(\.router) var router

    @State private var encryptionEnabled: Bool = UserData.General.Security.encryptionEnabled
    @State private var dnssecEnabled: Bool = UserData.General.Security.dnssecEnabled
    @State private var p2pEnabled: Bool = UserData.General.Security.p2pEnabled
    @State private var messageRetractionEnabled: Bool = UserData.General.Security.messageRetractionEnabled
    @State private var messageRetractionTime: MessageRetraction = UserData.General.Security.messageRetractionTime
    @State private var screenshotProtectionEnabled: Bool = UserData.General.Security.screenshotProtectionEnabled

    @State private var currentUserJid: String = ""

    var body: some View {
        // Content
        Form {
            Group {
                // Encryption
                Section {
                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "key") },
                        title: L10n.Security.EncryptionEnabled.header,
                        trailingItem: {
                            HStack(spacing: UIConstants.defaultSpacing) {
                                if !encryptionEnabled {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.body2semibold)
                                        .foregroundStyle(Color.Rainbow.red800)
                                }

                                SharedToggle(isOn: $encryptionEnabled)
                            }
                        }
                    )
                    .onChange(of: encryptionEnabled) { _, newValue in
                        UserData.General.Security.encryptionEnabled = newValue
                        guard !newValue else { return }

                        router.showAlert(
                            .alert,
                            title: L10n.Security.EncryptionEnabled.alert,
                            subtitle: L10n.Security.EncryptionEnabled.description
                        ) {
                            Button(L10n.Global.cancel, role: .cancel) {
                                encryptionEnabled = true
                                UserData.General.Security.encryptionEnabled = true
                            }

                            Button(L10n.Security.EncryptionEnabled.disable, role: .destructive) {
                                router.showStatusToast(.warning(title: L10n.Security.EncryptionEnabled.toast))
                            }
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "key.shield",
                        title: L10n.EncryptionKeys.title,
                        actionIconType: .app
                    ) {
                        Task { await appStore.send(.keys(.getKeysInfo(jid: currentUserJid))) }
                        router.showScreen(.push) { _ in
                            EncryptionKeysScreen()
                        }
                    }
                } footer: {
                    Text(L10n.Security.EncryptionEnabled.footer)
                }

                // Security preferences
                Section {
                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "wifi.router") },
                        title: L10n.Security.dnssecEnabled,
                        trailingItem: {
                            SharedToggle(isOn: $dnssecEnabled)
                        }
                    )
                    .onChange(of: dnssecEnabled) { _, newValue in
                        UserData.General.Security.dnssecEnabled = newValue
                    }

                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "phone") },
                        title: L10n.Security.p2pEnabled,
                        trailingItem: {
                            SharedToggle(isOn: $p2pEnabled)
                        }
                    )
                    .onChange(of: p2pEnabled) { _, newValue in
                        UserData.General.Security.p2pEnabled = newValue
                    }
                } footer: {
                    Text(L10n.Security.NetworkBlock.footer)
                }

                // Message retraction
                Section {
                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "envelope.badge.shield.half.filled") },
                        title: L10n.Security.MessageRetraction.header,
                        trailingItem: {
                            SharedToggle(isOn: $messageRetractionEnabled)
                        }
                    )
                    .onChange(of: messageRetractionEnabled) { _, newValue in
                        UserData.General.Security.messageRetractionEnabled = newValue
                    }

                    if messageRetractionEnabled {
                        SharedWheelPicker(selection: $messageRetractionTime, title: \.title)
                            .onChange(of: messageRetractionTime) { _, newValue in
                                UserData.General.Security.messageRetractionTime = newValue
                            }
                    }
                } footer: {
                    Text(L10n.Security.MessageRetraction.footer)
                }

                // Screenshots
                Section {
                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "photo.badge.checkmark") },
                        title: L10n.Security.ScreenshotProtection.header,
                        trailingItem: {
                            SharedToggle(isOn: $screenshotProtectionEnabled)
                        }
                    )
                    .onChange(of: screenshotProtectionEnabled) { _, newValue in
                        UserData.General.Security.screenshotProtectionEnabled = newValue
                    }
                } footer: {
                    Text(L10n.Security.ScreenshotProtection.footer)
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.General.security)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left")
            ) {
                router.dismissScreen()
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                if let acc = state.accounts.list.first?.bareJidStr, acc != currentUserJid {
                    currentUserJid = acc
                }
            }
        }
    }
}
