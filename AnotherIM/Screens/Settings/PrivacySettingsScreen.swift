import SwiftfulRouting
import SwiftUI

struct PrivacySettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        Form {
            messagingSection
            incomingSection
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.General.privacy,
            subtitle: nil,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
    }
}

private extension PrivacySettingsScreen {
    var messagingSection: some View {
        Section {
            settingsToggleRow(
                icon: "checkmark.bubble",
                title: L10n.Privacy.Messaging.delivery,
                isOn: deliveryReceiptsBinding
            )

            settingsToggleRow(
                icon: "ellipsis.bubble",
                title: L10n.Privacy.Messaging.typing,
                isOn: typingStatusBinding
            )
        } header: {
            Text(L10n.Privacy.Messaging.header)
        } footer: {
            Text(L10n.Privacy.Messaging.footer)
        }
    }

    var incomingSection: some View {
        Section {
            settingsToggleRow(
                icon: "questionmark.video",
                title: L10n.Privacy.Incoming.calls,
                isOn: callsFromUnknownBinding
            )
        } header: {
            Text(L10n.Privacy.Incoming.header)
        } footer: {
            Text(L10n.Privacy.Incoming.footer)
        }
    }

    var deliveryReceiptsBinding: Binding<Bool> {
        Binding(
            get: { env.privacySettings.deliveryReceipts },
            set: { enabled in
                Task {
                    await env.setDeliveryReceiptsEnabled(enabled)
                }
            }
        )
    }

    var typingStatusBinding: Binding<Bool> {
        Binding(
            get: { env.privacySettings.typingStatus },
            set: { enabled in
                env.setTypingStatusEnabled(enabled)
            }
        )
    }

    var callsFromUnknownBinding: Binding<Bool> {
        Binding(
            get: { env.privacySettings.callsFromUnknown },
            set: { enabled in
                env.setCallsFromUnknownEnabled(enabled)
            }
        )
    }

    func settingsToggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        SharedListAttributedRow(
            leadingItem: {
                SharedSettingsItemSystemIcon(iconName: icon)
            },
            title: title,
            trailingItem: {
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .tint(Color.Material.Elements.active)
            }
        )
    }
}
