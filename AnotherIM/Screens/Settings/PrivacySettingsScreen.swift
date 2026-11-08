import SwiftfulRouting
import SwiftUI

struct PrivacySettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        Form {
            messagingSection
            incomingSection
            blockingSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsGeneralPrivacy),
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
                title: String(localized: .privacyMessagingDelivery),
                isOn: deliveryReceiptsBinding
            )

            settingsToggleRow(
                icon: "ellipsis.bubble",
                title: String(localized: .privacyMessagingTyping),
                isOn: typingStatusBinding
            )
        } header: {
            Text(.privacyMessagingHeader)
        } footer: {
            Text(.privacyMessagingFooter)
        }
    }

    var incomingSection: some View {
        Section {
            settingsToggleRow(
                icon: "questionmark.bubble",
                title: String(localized: .privacyIncomingMessages),
                isOn: messagesFromUnknownBinding
            )

            settingsToggleRow(
                icon: "questionmark.video",
                title: String(localized: .privacyIncomingCalls),
                isOn: callsFromUnknownBinding
            )
        } header: {
            Text(.privacyIncomingHeader)
        } footer: {
            Text(.privacyIncomingFooter)
        }
    }

    /// XEP-0191, per account (NOTIFY.md §4).
    @ViewBuilder
    var blockingSection: some View {
        let accounts = env.accounts.filter(\.enabled)
        if !accounts.isEmpty {
            Section {
                ForEach(accounts) { account in
                    SharedListAttributedRow(
                        leadingItem: {
                            SharedSettingsItemSystemIcon(iconName: "person.crop.circle.badge.xmark")
                        },
                        title: accounts.count == 1
                            ? String(localized: .settingsAccountBlockingHeader)
                            : account.bareJID.rawValue,
                        trailingItem: {
                            SharedSettingsAccessoryItem(type: .app)
                        },
                        action: {
                            router.showScreen(.push) { _ in
                                BlockedContactsScreen(appEnv: env, account: account.bareJID)
                            }
                        }
                    )
                }
            } header: {
                Text(.settingsAccountBlockingHeader)
            }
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
                Task {
                    await env.setTypingStatusEnabled(enabled)
                }
            }
        )
    }

    var messagesFromUnknownBinding: Binding<Bool> {
        Binding(
            get: { env.privacySettings.messagesFromUnknown },
            set: { enabled in
                Task {
                    await env.setMessagesFromUnknownEnabled(enabled)
                }
            }
        )
    }

    var callsFromUnknownBinding: Binding<Bool> {
        Binding(
            get: { env.privacySettings.callsFromUnknown },
            set: { enabled in
                Task {
                    await env.setCallsFromUnknownEnabled(enabled)
                }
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
                    .tint(SharedStyle.Colors.Elements.active)
            }
        )
    }
}
