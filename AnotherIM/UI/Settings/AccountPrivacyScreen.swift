import SwiftfulRouting
import SwiftUI
import UIKit

/// An account's privacy (libtacky 1.4.0, libtacky#88), opened from its page, as anotherim-js's account page has it
/// (views/preferences.ts `#privacySyncCard`, `#strangersCard`, `#seenCard`): first whether this device takes the
/// account's choices (`privacy_local` off) with "Not synced yet" while a choice waits for the account to connect and
/// how many other devices keep their own, then unknown users and what
/// the people you talk to see. Held off until the account's status is read.
struct AccountPrivacyScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    let account: BareJID

    var body: some View {
        let isRead = env.privacySettings.accounts[account] != nil
        KitForm {
            KitSection(note: Self.note(env.privacySettings, account: account)) {
                SettingsToggleRow(icon: .synced(.current), title: DeviceKind.current.syncedTitle, isOn: Self.synced(env, account: account))
            }
            .disabled(!isRead)
            KitSection(title: String(localized: "Settings.privacy.strangers", defaultValue: "Unknown users")) {
                SettingsToggleRow(icon: .strangerMessages, title: String(localized: .privacyIncomingMessages), isOn: binding(.messagesFromStrangers))
                SettingsToggleRow(icon: .strangerCalls, title: String(localized: .privacyIncomingCalls), isOn: binding(.callsFromStrangers))
                SettingsToggleRow(
                    icon: .contactsFirst,
                    title: String(localized: "Privacy.contactsFirst", defaultValue: "Ask to be a contact before messaging"),
                    subtitle: String(localized: "Privacy.contactsFirst.subtitle", defaultValue: "Some servers refuse strangers’ messages anyway"),
                    isOn: binding(.contactsFirst)
                )
            }
            .disabled(!isRead)
            KitSection(title: String(localized: "Settings.privacy.people", defaultValue: "What the people you talk to see")) {
                SettingsToggleRow(icon: .receipts, title: String(localized: .privacyMessagingDelivery), isOn: binding(.sendChatMarkers))
                // private rooms get our read markers; public ones only when asked (libtacky 1.2.22)
                SettingsToggleRow(
                    icon: .roomReceipts,
                    title: String(localized: "Privacy.roomMarkersPublic", defaultValue: "Read receipts in public rooms"),
                    isOn: binding(.roomMarkersPublic)
                )
                .disabled(!env.privacySettings.isOn(.sendChatMarkers, account: account))
                SettingsToggleRow(icon: .typing, title: String(localized: .privacyMessagingTyping), isOn: binding(.sendChatStates))
                SettingsToggleRow(
                    icon: .lastActive,
                    title: String(localized: "Privacy.lastActive", defaultValue: "Share when I was last active"),
                    isOn: binding(.shareLastActive)
                )
            }
            .disabled(!isRead)
        }
        .settingsPage(SettingsPage.privacy.title)
    }

    /// on, this device takes the account's choices: `privacy_local` off
    static func synced(_ env: AppEnvironment, account: BareJID) -> Binding<Bool> {
        Binding(
            get: { !env.privacySettings.isLocal(account) },
            set: { synced in Task { await env.setPrivacyLocal(!synced, account: account) } }
        )
    }

    /// the facts under the switch: a choice that waits for the account to connect, how many other devices keep their own
    static func note(_ settings: AppPrivacySettings, account: BareJID) -> String? {
        let unsynced = settings.isUnsynced(account) ? String(localized: "Privacy.notSynced", defaultValue: "Not synced yet") : nil
        let lines = [unsynced, othersLocal(settings, account: account)].compactMap(\.self)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// how many other devices keep their own, when any do
    static func othersLocal(_ settings: AppPrivacySettings, account: BareJID) -> String? {
        let count = settings.othersLocal(account)
        guard count > 0 else { return nil }
        return String(localized: "Privacy.othersLocal", defaultValue: "\(count) other devices keep their own")
    }

    private func binding(_ choice: PrivacyChoice) -> Binding<Bool> {
        Binding(
            get: { env.privacySettings.isOn(choice, account: account) },
            set: { on in Task { await env.setPrivacyChoice(choice, on: on, account: account) } }
        )
    }
}

/// The accounts, from Privacy's Account privacy or Blocked contacts: the rows of Settings without their switches,
/// each opening that account's Privacy or its blocked list, the pages its own page has too.
struct PrivacyAccountsScreen: View {
    enum Destination: CaseIterable {
        case privacy, blocked

        var icon: SettingsIcon {
            switch self {
            case .privacy: .privacy
            case .blocked: .blocked
            }
        }

        var title: String {
            switch self {
            case .privacy: String(localized: "Privacy.accounts", defaultValue: "Account privacy")
            case .blocked: String(localized: .settingsAccountBlockingHeader)
            }
        }

        /// a blocked list is read from the server, so only enabled accounts have one to show
        func lists(enabled: Bool) -> Bool {
            self == .privacy || enabled
        }

        func page(of account: BareJID) -> Page {
            switch self {
            case .privacy: .accountPrivacy(account)
            case .blocked: .blockedContacts(account)
            }
        }
    }

    enum Page: Equatable {
        case accountPrivacy(BareJID)
        case blockedContacts(BareJID)
    }

    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: SettingsViewModel
    let destination: Destination

    init(viewModel: @escaping @autoclosure () -> SettingsViewModel, destination: Destination) {
        _viewModel = StateObject(wrappedValue: viewModel())
        self.destination = destination
    }

    var body: some View {
        KitForm {
            Section {
                ForEach(viewModel.accounts.filter { destination.lists(enabled: viewModel.isEnabled($0)) }) { account in
                    SettingsAccountRow(
                        account: account,
                        isEnabled: .constant(viewModel.isEnabled(account)),
                        avatars: env.avatars,
                        hasSwitch: false,
                        onOpen: { open(destination.page(of: account.id)) }
                    )
                }
            }
        }
        .settingsPage(String(localized: .settingsAccountsHeader))
        .task(id: env.accountsRevision) {
            await viewModel.activate()
        }
    }

    private func open(_ page: Page) {
        router.showScreen(.push) { _ in
            switch page {
            case .accountPrivacy(let account): AccountPrivacyScreen(account: account)
            case .blockedContacts(let account): BlockedContactsScreen(appEnv: env, account: account)
            }
        }
    }
}

/// which device this is, for the words and glyphs that name it
enum DeviceKind {
    case iPhone, iPad, mac

    @MainActor static var current: DeviceKind {
        if ProcessInfo.processInfo.isMacCatalystApp { return .mac }
        return UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
    }

    var syncedTitle: String {
        switch self {
        case .iPhone: String(localized: "Privacy.syncedOn.iphone", defaultValue: "Synced on this iPhone")
        case .iPad: String(localized: "Privacy.syncedOn.ipad", defaultValue: "Synced on this iPad")
        case .mac: String(localized: "Privacy.syncedOn.mac", defaultValue: "Synced on this Mac")
        }
    }

    var symbol: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        }
    }
}

extension View {
    /// "Privacy settings changed on another device", once for each burst `AppEnvironment` gathers
    func privacySyncedToast() -> some View {
        modifier(PrivacySyncedToast())
    }
}

struct PrivacySyncedToast: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router

    func body(content: Content) -> some View {
        content.onChange(of: env.privacySyncedNotices) {
            router.showStatusToast(.normal(
                iconName: "hand.raised",
                title: Self.title(changed: env.privacySyncedAccounts, accountsHere: env.accounts.count)
            ))
        }
    }

    /// the accounts named once there is more than one to tell apart
    static func title(changed: [BareJID], accountsHere: Int) -> String {
        guard accountsHere > 1, !changed.isEmpty else {
            return String(localized: "Privacy.synced", defaultValue: "Privacy settings changed on another device")
        }
        let names = changed.map(\.rawValue).formatted(.list(type: .and))
        return String(localized: "Privacy.synced.account", defaultValue: "Privacy settings of \(names) changed on another device")
    }
}
