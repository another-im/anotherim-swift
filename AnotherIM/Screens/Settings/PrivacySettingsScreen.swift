import SwiftfulRouting
import SwiftUI

/// Settings' privacy page: what others learn from us (receipts, typing,
/// when we were last active), who gets a message through, links and files,
/// what history is kept here and on the server, and each account's block
/// list. The rows past the first four are anotherim-js's Privacy card
/// (views/preferences.ts, `#privacy`), titles and subtitles in its words,
/// their values in libtacky's setting table (`PrivacySwitch`).
struct PrivacySettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var serverHistory: ServerHistory
    @StateObject private var relay: RelayAvailability
    @State private var asksToStopPreserving = false
    @State private var stopPhrase = ""

    init(appEnv: AppEnvironment) {
        _serverHistory = StateObject(wrappedValue: ServerHistory(appEnv: appEnv))
        _relay = StateObject(wrappedValue: RelayAvailability(appEnv: appEnv))
    }

    var body: some View {
        Form {
            messagingSection
            incomingSection
            linksSection
            relaySection
            historySection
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
        .task(id: env.accountsRevision) {
            await env.reloadPrivacySwitches()
            await serverHistory.load(accounts: env.accounts.filter(\.enabled).map(\.bareJID))
            await relay.load(accounts: env.accounts.filter(\.enabled).map(\.bareJID))
        }
        .task {
            await serverHistory.reloadWhenReady { env.accounts.filter(\.enabled).map(\.bareJID) }
        }
        .alert(Self.stopPreservingTitle, isPresented: $asksToStopPreserving) {
            TextField(Self.stopPreservingPhrase, text: $stopPhrase)
                .autocorrectionDisabled()
            Button(.globalCancel, role: .cancel) {
                stopPhrase = ""
            }
            // Live only once the phrase is typed: a wrong one would close
            // the alert with the switch still on and nothing said.
            Button(String(localized: "Privacy.preserveHistory.stop.delete", defaultValue: "Delete"), role: .destructive) {
                let typed = stopPhrase
                stopPhrase = ""
                guard Self.confirmsStop(typed) else { return }
                Task { await env.setPrivacySwitch(.preserveHistory, on: false) }
            }
            .disabled(!Self.confirmsStop(stopPhrase))
        } message: {
            Text(Self.stopPreservingMessage)
        }
        .alert(
            .globalError,
            isPresented: Binding(
                get: { serverHistory.errorMessage != nil },
                set: { if !$0 { serverHistory.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(serverHistory.errorMessage ?? "")
        }
    }
}

// MARK: - Turning history preservation off

extension PrivacySettingsScreen {
    static let stopPreservingTitle = String(localized: "Privacy.preserveHistory.stop.title", defaultValue: "Stop preserving history?")

    /// What libtacky erases, said in full, as the web's confirmation lists it.
    static let stopPreservingMessage = String(
        localized: "Privacy.preserveHistory.stop.message",
        defaultValue: """
        This deletes from this device, for every account: earlier versions of edited messages; what retracted \
        messages said, and their downloaded files; the cleared (archived) history of chats. From then on an edit \
        overwrites the message, a retraction wipes it, and clearing a chat deletes its history. This cannot be undone. \
        Type “Yes, I understand” to go on.
        """
    )

    static let stopPreservingPhrase = String(localized: "Privacy.preserveHistory.stop.phrase", defaultValue: "Yes, I understand")

    /// A typed phrase before the purge (the web's, the user, 2026-10-26:
    /// "like to type 'Yes, I understand'"): case and the spaces around it
    /// aside, it must be the phrase.
    static func confirmsStop(_ typed: String) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(stopPreservingPhrase, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// The relay-only row's subtitle, from what the servers offer (`relaySection`).
    static func relayOnlySubtitle(_ cover: RelayAvailability.Cover) -> String {
        switch cover {
        case .none:
            String(localized: "Privacy.relayOnly.noRelay", defaultValue: "Your server has no relay for calls.")

        case .some:
            String(localized: "Privacy.relayOnly.someRelay", defaultValue: "Calls fail on accounts whose server has no relay.")

        case .all, .unknown:
            String(localized: "Privacy.relayOnly.subtitle", defaultValue: "Calls and direct files go through your server.")
        }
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

            subtitledToggleRow(
                icon: "clock",
                title: String(localized: "Privacy.lastActive", defaultValue: "Share when I was last active"),
                subtitle: String(
                    localized: "Privacy.lastActive.subtitle",
                    defaultValue: "Contacts see how long ago you last used another.im. You see theirs either way."
                ),
                isOn: switchBinding(.shareLastActive)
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
                isOn: switchBinding(.messagesFromStrangers)
            )

            settingsToggleRow(
                icon: "questionmark.video",
                title: String(localized: .privacyIncomingCalls),
                isOn: switchBinding(.callsFromStrangers)
            )

            subtitledToggleRow(
                icon: "person.badge.clock",
                title: String(localized: "Privacy.contactsFirst", defaultValue: "Ask to be a contact before messaging"),
                subtitle: String(
                    localized: "Privacy.contactsFirst.subtitle",
                    defaultValue: """
                    A chat with someone who has not accepted you shows a contact request instead of a message box. \
                    Servers that refuse messages from strangers make this the only way anyway.
                    """
                ),
                isOn: switchBinding(.contactsFirst)
            )
        } header: {
            Text(.privacyIncomingHeader)
        } footer: {
            Text(.privacyIncomingFooter)
        }
    }

    /// XEP-0511 link previews and XEP-0385 metadata beside OMEMO 0.3: what
    /// leaves this device about a link or a file.
    var linksSection: some View {
        Section {
            subtitledToggleRow(
                icon: "link",
                title: String(localized: "Privacy.linkPreviews", defaultValue: "Link previews"),
                subtitle: linkPreviewsSubtitle,
                isOn: switchBinding(.linkPreviews)
            )

            subtitledToggleRow(
                icon: "doc.badge.ellipsis",
                title: String(localized: "Privacy.legacyFileMetadata", defaultValue: "Keep metadata for legacy clients"),
                subtitle: String(
                    localized: "Privacy.legacyFileMetadata.subtitle",
                    defaultValue: """
                    For devices with only the old OMEMO, file names, sizes and types are sent unencrypted, and \
                    servers may read them. Off: files arrive unnamed on those devices.
                    """
                ),
                isOn: switchBinding(.legacyFileMetadata)
            )
        } header: {
            Text(String(localized: "Privacy.links.header", defaultValue: "Links and files"))
        }
    }

    /// "Hide my IP address from contacts" (`ice_relay_only`, off by
    /// default; anotherim-js views/preferences.ts `#relayOnlyRow`): calls
    /// and direct files only through the server's TURN relay. Where no
    /// online account's server lists one the switch would leave every call
    /// dead, so it can be turned off there but not on; where some lack one,
    /// the subtitle says calls there fail.
    var relaySection: some View {
        let on = env.privacySettings.isOn(.relayOnly)
        return Section {
            subtitledToggleRow(
                icon: "network.badge.shield.half.filled",
                title: String(localized: "Privacy.relayOnly", defaultValue: "Hide my IP address from contacts"),
                subtitle: Self.relayOnlySubtitle(relay.cover),
                isOn: switchBinding(.relayOnly)
            )
            .disabled(relay.cover == .none && !on)
        } header: {
            Text(String(localized: "Privacy.calls.header", defaultValue: "Calls"))
        }
    }

    /// The web's words, unless the switch is on in libtacky's default
    /// `sender`: previews are shown and none is fetched, so they would
    /// claim a disclosure that does not happen.
    var linkPreviewsSubtitle: String {
        if env.privacySettings.isOn(.linkPreviews), !env.privacySettings.linkPreviewsSent {
            return String(
                localized: "Privacy.linkPreviews.subtitle.received",
                defaultValue: """
                On, the previews a sender attached are shown; a link you send gets none, so this device opens no \
                page. Turned off and on again, yours get one too: this device opens the page, and the site sees \
                your address.
                """
            )
        }
        return String(
            localized: "Privacy.linkPreviews.subtitle",
            defaultValue: """
            On, previews are shown and a link you send gets one: this device opens its page, so the site \
            sees your address; never in secret chats.
            """
        )
    }

    /// Kept history: this device's earlier versions (`preserve_history`),
    /// and the server's archive (XEP-0441), the latter only while an online
    /// account's server lets it be set.
    var historySection: some View {
        Section {
            subtitledToggleRow(
                icon: "clock.arrow.circlepath",
                title: String(localized: "Privacy.preserveHistory", defaultValue: "Preserve complete history"),
                subtitle: String(
                    localized: "Privacy.preserveHistory.subtitle",
                    defaultValue: """
                    Keeps every earlier version of a message on this device: the text before each edit, and what a \
                    retracted message said. The sender is not told. Off: only the latest version is kept.
                    """
                ),
                isOn: preserveHistoryBinding
            )

            if !serverHistory.accounts.isEmpty {
                subtitledToggleRow(
                    icon: "server.rack",
                    title: String(localized: "Privacy.serverHistory", defaultValue: "Keep history on the server"),
                    subtitle: serverHistory.accounts.count > 1
                        ? String(
                            localized: "Privacy.serverHistory.subtitle.many",
                            defaultValue: """
                            Your servers keep your messages so your other devices and a new sign-in can catch up. \
                            Off: they cannot catch up on messages they missed. For every account.
                            """
                        )
                        : String(
                            localized: "Privacy.serverHistory.subtitle",
                            defaultValue: """
                            Your server keeps your messages so your other devices and a new sign-in can catch up. \
                            Off: they cannot catch up on messages they missed.
                            """
                        ),
                    isOn: Binding(
                        get: { serverHistory.keeps },
                        set: { on in Task { await serverHistory.setKeep(on) } }
                    )
                )
            }
        } header: {
            Text(String(localized: "Privacy.history.header", defaultValue: "History"))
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

    func switchBinding(_ setting: PrivacySwitch) -> Binding<Bool> {
        Binding(
            get: { env.privacySettings.isOn(setting) },
            set: { on in
                Task {
                    await env.setPrivacySwitch(setting, on: on)
                }
            }
        )
    }

    /// Turning it on is written at once; off asks first, since libtacky
    /// then purges what it kept, with no undo.
    var preserveHistoryBinding: Binding<Bool> {
        Binding(
            get: { env.privacySettings.isOn(.preserveHistory) },
            set: { on in
                if on {
                    Task { await env.setPrivacySwitch(.preserveHistory, on: true) }
                } else {
                    stopPhrase = ""
                    asksToStopPreserving = true
                }
            }
        )
    }

    /// A switch whose effect needs saying: the web's subtitle under the title.
    func subtitledToggleRow(icon: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: SharedStyle.Spacing.default) {
            SharedSettingsItemSystemIcon(iconName: icon)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                Text(subtitle)
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(SharedStyle.Colors.Elements.active)
        }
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
