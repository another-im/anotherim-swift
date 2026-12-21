import SwiftfulRouting
import SwiftUI

/// Privacy, in anotherim-js's cards (views/preferences.ts, `#privacy`; settings categories note, 2026-12-02): Account
/// privacy and Blocked contacts, each through the accounts list to that account's page (unknown users, what the
/// people you talk to see, since libtacky 1.4.0; its blocked list); what sites and servers see (link previews, file
/// metadata and Hide my IP address in one card), and history (this device's and the server's).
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
        KitForm {
            Section {
                ForEach(Self.accountRows, id: \.self) { destination in
                    SettingsLinkRow(icon: destination.icon, title: destination.title) {
                        router.showScreen(.push) { _ in
                            PrivacyAccountsScreen(viewModel: SettingsViewModel(appEnv: env), destination: destination)
                        }
                    }
                }
            }
            sitesSection
            historySection
        }
        .settingsPage(SettingsPage.privacy.title)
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
            // live only once the phrase is typed: a wrong one would close the alert with the switch still on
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
            isPresented: Binding(get: { serverHistory.errorMessage != nil }, set: { if !$0 { serverHistory.errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(serverHistory.errorMessage ?? "")
        }
    }
}

extension PrivacySettingsScreen {
    /// two ways to an account's pages, through the accounts list
    static let accountRows = PrivacyAccountsScreen.Destination.allCases
}

// MARK: - Turning history preservation off

extension PrivacySettingsScreen {
    static let stopPreservingTitle = String(localized: "Privacy.preserveHistory.stop.title", defaultValue: "Stop preserving history?")

    /// what libtacky erases, said in full, as the web's confirmation lists it
    static let stopPreservingMessage = String(
        localized: "Privacy.preserveHistory.stop.message",
        defaultValue: """
        This deletes from this device, for every account: earlier versions of edited messages; what retracted \
        messages said, and their downloaded files; the cleared (archived) history of chats. From then on an edit \
        overwrites the message, a retraction wipes it, and clearing a chat deletes its history. This cannot be undone. \
        Type “Yes, I understand” to go on
        """
    )

    static let stopPreservingPhrase = String(localized: "Privacy.preserveHistory.stop.phrase", defaultValue: "Yes, I understand")

    /// case and the spaces around it aside, it must be the phrase
    static func confirmsStop(_ typed: String) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(stopPreservingPhrase, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// the relay-only row's line, from what the servers offer
    static func relayOnlySubtitle(_ cover: RelayAvailability.Cover) -> String {
        switch cover {
        case .none:
            String(localized: "Privacy.relayOnly.noRelay", defaultValue: "Your server has no relay")

        case .some:
            String(localized: "Privacy.relayOnly.someRelay", defaultValue: "Calls fail on accounts whose server has no relay")

        case .all, .unknown:
            String(localized: "Privacy.relayOnly.subtitle", defaultValue: "Uses a relay")
        }
    }
}

private extension PrivacySettingsScreen {
    /// what leaves this device about a link or a file, and Hide my IP address (`ice_relay_only`): calls and direct
    /// files through the server's relay only; where no online account's server has one it can be turned off, not on
    var sitesSection: some View {
        let relayOn = env.privacySettings.isOn(.relayOnly)
        return KitSection(
            title: String(localized: "Settings.privacy.sites", defaultValue: "What sites and servers see"),
            note: String(
                localized: "Privacy.links.footer",
                defaultValue: """
                With link previews for all, sites you link to can see your IP address. With metadata on, servers can \
                see file names, sizes and types
                """
            )
        ) {
            KitPickerRow(
                title: String(localized: "Privacy.linkPreviews", defaultValue: "Link previews"),
                value: env.privacySettings.linkPreviews.title,
                selection: Binding(
                    get: { env.privacySettings.linkPreviews },
                    set: { choice in Task { await env.setLinkPreviews(choice) } }
                ),
                leading: { SettingsIcon.linkPreviews.tile },
                options: {
                    ForEach(TackyLinkPreviewSetting.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
            )
            SettingsToggleRow(
                icon: .fileMetadata,
                title: String(localized: "Privacy.legacyFileMetadata", defaultValue: "Keep metadata for legacy clients"),
                isOn: switchBinding(.legacyFileMetadata)
            )
            SettingsToggleRow(
                icon: .hideIP,
                title: String(localized: "Privacy.relayOnly", defaultValue: "Hide my IP address from contacts"),
                subtitle: Self.relayOnlySubtitle(relay.cover),
                isOn: switchBinding(.relayOnly)
            )
            .disabled(relay.cover == .none && !relayOn)
            SettingsToggleRow(
                icon: .profilePictures,
                title: String(localized: "Privacy.profilePictures", defaultValue: "Show profile pictures"),
                subtitle: String(localized: "Privacy.profilePictures.subtitle", defaultValue: "When off, other people’s pictures are not fetched"),
                isOn: switchBinding(.profileStyles)
            )
        }
    }

    /// this device's earlier versions (`preserve_history`) and the server's archive (XEP-0441), the latter only while
    /// an online account's server lets it be set
    var historySection: some View {
        KitSection(title: String(localized: "Privacy.history.header", defaultValue: "History")) {
            SettingsToggleRow(
                icon: .preserveHistory,
                title: String(localized: "Privacy.preserveHistory", defaultValue: "Preserve complete history"),
                subtitle: String(
                    localized: "Privacy.preserveHistory.subtitle",
                    defaultValue: "When on, edited and retracted messages are kept on this device. The sender is not told"
                ),
                isOn: Binding(
                    get: { env.privacySettings.isOn(.preserveHistory) },
                    set: { on in
                        if on {
                            Task { await env.setPrivacySwitch(.preserveHistory, on: true) }
                        } else {
                            // off purges what was kept, with no undo: asked first
                            stopPhrase = ""
                            asksToStopPreserving = true
                        }
                    }
                )
            )
            if !serverHistory.accounts.isEmpty {
                SettingsToggleRow(
                    icon: .serverHistory,
                    title: String(localized: "Privacy.serverHistory", defaultValue: "Keep history on the server"),
                    subtitle: serverHistory.accounts.count > 1
                        ? String(localized: "Privacy.serverHistory.subtitle.many", defaultValue: "For every account")
                        : nil,
                    isOn: Binding(
                        get: { serverHistory.keeps },
                        set: { on in Task { await serverHistory.setKeep(on) } }
                    )
                )
            }
        }
    }

    func switchBinding(_ setting: PrivacySwitch) -> Binding<Bool> {
        Binding(
            get: { env.privacySettings.isOn(setting) },
            set: { on in Task { await env.setPrivacySwitch(setting, on: on) } }
        )
    }
}
