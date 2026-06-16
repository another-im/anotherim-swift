import SwiftUI

struct PrivacySettingsScreen: View {
    @Environment(\.router) var router

    @State private var deliveryReceipts: Bool = UserData.General.Privacy.deliveryReceipts
    @State private var readReceipts: Bool = UserData.General.Privacy.readReceipts
    @State private var typingStatus: Bool = UserData.General.Privacy.typingStatus
    @State private var onlineStatus: Bool = UserData.General.Privacy.onlineStatus
    @State private var messagesFromUnknown: Bool = UserData.General.Privacy.messagesFromUnknown
    @State private var callsFromUnknown: Bool = UserData.General.Privacy.callsFromUnknown
    @State private var shareSoftwareVersion: Bool = UserData.General.Privacy.shareSoftwareVersion
    @State private var useFallbackServers: Bool = UserData.General.Privacy.useFallbackServers

    var body: some View {
        // Content
        Form {
            Group {
                // Messaging
                Section {
                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "checkmark.bubble") },
                        title: L10n.Privacy.Messaging.delivery,
                        trailingItem: {
                            SharedToggle(isOn: $deliveryReceipts)
                    })
                    .onChange(of: deliveryReceipts) { _, newValue in
                        UserData.General.Privacy.deliveryReceipts = newValue
                    }

                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "text.bubble") },
                        title: L10n.Privacy.Messaging.read,
                        trailingItem: {
                            SharedToggle(isOn: $readReceipts)
                    })
                    .onChange(of: readReceipts) { _, newValue in
                        UserData.General.Privacy.readReceipts = newValue
                    }

                    SharedListAttributedRow(
                        leadingItem: { SharedSettingsItemSystemIcon(iconName: "ellipsis.bubble") },
                        title: L10n.Privacy.Messaging.typing,
                        trailingItem: {
                            SharedToggle(isOn: $typingStatus)
                    })
                    .onChange(of: typingStatus) { _, newValue in
                        UserData.General.Privacy.typingStatus = newValue
                    }
                } header: {
                    Text(L10n.Privacy.Messaging.header)
                } footer: {
                    Text(L10n.Privacy.Messaging.footer)
                }
            }

            // Activity
            Section {
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "eye") },
                    title: L10n.Privacy.Activity.online,
                    trailingItem: {
                        SharedToggle(isOn: $onlineStatus)
                })
                .onChange(of: onlineStatus) { _, newValue in
                    UserData.General.Privacy.onlineStatus = newValue
                }
            } header: {
                Text(L10n.Privacy.Activity.header)
            } footer: {
                Text(L10n.Privacy.Activity.footer)
            }

            // Incoming
            Section {
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "questionmark.bubble") },
                    title: L10n.Privacy.Incoming.messages,
                    trailingItem: {
                        SharedToggle(isOn: $messagesFromUnknown)
                })
                .onChange(of: messagesFromUnknown) { _, newValue in
                    UserData.General.Privacy.messagesFromUnknown = newValue
                }

                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "questionmark.video") },
                    title: L10n.Privacy.Incoming.calls,
                    trailingItem: {
                        SharedToggle(isOn: $callsFromUnknown)
                })
                .onChange(of: callsFromUnknown) { _, newValue in
                    UserData.General.Privacy.callsFromUnknown = newValue
                }
            } header: {
                Text(L10n.Privacy.Incoming.header)
            } footer: {
                Text(L10n.Privacy.Incoming.footer)
            }

            // Software
            Section {
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "iphone") },
                    title: L10n.Privacy.Software.version,
                    trailingItem: {
                        SharedToggle(isOn: $shareSoftwareVersion)
                })
                .onChange(of: shareSoftwareVersion) { _, newValue in
                    UserData.General.Privacy.shareSoftwareVersion = newValue
                }
            } header: {
                Text(L10n.Privacy.Software.header)
            } footer: {
                Text(L10n.Privacy.Software.footer)
            }

            // Calls
            Section {
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "phone.badge.waveform") },
                    title: L10n.Privacy.Calls.turn,
                    trailingItem: {
                        SharedToggle(isOn: $useFallbackServers)
                })
                .onChange(of: useFallbackServers) { _, newValue in
                    UserData.General.Privacy.useFallbackServers = newValue
                }
            } header: {
                Text(L10n.Privacy.Calls.header)
            } footer: {
                Text(L10n.Privacy.Calls.footer)
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.General.privacy)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left"),
            ) {
                router.dismissScreen()
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}
