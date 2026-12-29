import SwiftfulRouting
import SwiftUI

/// The settings' pages: the main page's categories (anotherim-js's, the settings categories note of 2026-12-02) and
/// an account's page. In the wide window one opens in the pane beside the list, else it is pushed.
enum SettingsPage: Hashable {
    case account(BareJID)
    case privacy
    case security
    case notifications
    case appearance
    case folders
    case storage
    case licenses
    case debug

    /// a category's row and its page say the same word
    var title: String {
        switch self {
        case .account: String(localized: .settingsAccountTitle)
        case .privacy: String(localized: "Settings.category.privacy", defaultValue: "Privacy")
        case .security: String(localized: "Settings.category.security", defaultValue: "Security")
        case .notifications: String(localized: "Settings.category.notifications", defaultValue: "Notifications")
        case .appearance: String(localized: "Settings.category.appearance", defaultValue: "Appearance")
        case .folders: String(localized: "Folder.list.title", defaultValue: "Folders")
        case .storage: String(localized: "Settings.category.storage", defaultValue: "Data and storage")
        case .licenses: String(localized: "Settings.licenses.title", defaultValue: "Licenses")
        case .debug: String(localized: "Settings.debug.open", defaultValue: "Debug")
        }
    }
}

/// The wide window's settings pane: which page is open in it and what draws it.
@MainActor
@Observable
final class SettingsPane {
    private(set) var page: SettingsPage?
    private(set) var content: () -> AnyView = { AnyView(EmptyView()) }

    func show(_ page: SettingsPage, @ViewBuilder _ content: @escaping () -> some View) {
        self.content = { AnyView(content()) }
        self.page = page
    }

    func close() {
        page = nil
    }

    func forget(accountsBut kept: [BareJID]) {
        if case .account(let jid) = page, !kept.contains(jid) {
            close()
        }
    }
}

struct SettingsPaneView: View {
    let pane: SettingsPane

    var body: some View {
        RouterView { _ in
            if pane.page != nil {
                pane.content()
                    .environment(\.isSettingsPaneRoot, true)
            } else {
                Color(.systemGroupedBackground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.isInSettingsPane, true)
        .id(pane.page)
    }
}

extension EnvironmentValues {
    @Entry var settingsPane: SettingsPane?
    @Entry var isSettingsPaneRoot = false
    /// the page and every page it opens stand in the pane's narrow column (settings icons note, 2026-12-02)
    @Entry var isInSettingsPane = false
}

extension View {
    /// A settings row whose page is open in the pane: the whole row washed in the accent and said to be selected.
    func paneRow(_ isOpen: Bool) -> some View {
        listRowBackground(isOpen ? SharedStyle.Colors.Elements.active.opacity(0.12) : nil)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    /// A settings page: the grouped form under the own bar, Back where there is a page under it, the column no
    /// wider than 640 in the wide window's pane.
    func settingsPage<Trailing: View>(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) -> some View {
        modifier(SettingsPageChrome(title: title, trailing: trailing))
    }
}

private struct SettingsPageChrome<Trailing: View>: ViewModifier {
    @Environment(\.isInSettingsPane) private var isInSettingsPane
    let title: String
    let trailing: () -> Trailing

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .frame(maxWidth: isInSettingsPane ? SettingsMetrics.paneColumn : .infinity)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .kitBar(title, leading: { KitPageBack() }, trailing: trailing)
    }
}

enum SettingsMetrics {
    /// the pane's column (settings icons note, 2026-12-02)
    static let paneColumn: CGFloat = 640
}

/// The settings' row icons, one table: a contour SF Symbol and its system colour, one colour for one kind of thing
/// (settings icons note, 2026-12-02): privacy blue, security green, notifications red, appearance and folders indigo, storage and
/// debugging grey, strangers orange, network and links teal.
enum SettingsIcon {
    case privacy, security, notifications, appearance, folders, storage, debug
    case account, addAccount, status, visibility, power, network, password, storedPassword, linkDevice, backup
    case devices, sessions, history, blocked, capabilities, clearHistory, removeAccount, deleteAccount
    case receipts, roomReceipts, typing, lastActive, strangerMessages, strangerCalls, contactsFirst, synced(DeviceKind)
    case linkPreviews, fileMetadata, hideIP, profilePictures, preserveHistory, serverHistory
    case autolock, lockNow, biometry(String), muteAll(Bool), systemSettings
    case theme, accent, textSize, autofocus, styling, menuBar, autodownload, files, wifi, cellular
    case website, privacyPolicy, openSource, licenses, rate, collectLogs, logs, deleteLogs, server

    var symbol: String {
        switch self {
        case .privacy: "hand.raised"
        case .security: "lock"
        case .notifications: "bell"
        case .appearance: "paintpalette"
        case .folders: "folder"
        case .storage: "internaldrive"
        case .debug: "ladybug"
        case .account: "person.crop.circle"
        case .addAccount: "person.badge.plus"
        case .status: "face.smiling"
        case .visibility: "eye"
        case .power: "power"
        case .network: "network"
        case .password: "key"
        case .storedPassword: "key.horizontal"
        case .linkDevice: "qrcode"
        case .backup: "externaldrive"
        case .devices: "checkmark.shield"
        case .sessions: "laptopcomputer.and.iphone"
        case .history: "clock.arrow.2.circlepath"
        case .blocked: "person.crop.circle.badge.xmark"
        case .capabilities: "server.rack"
        case .clearHistory: "trash"
        case .removeAccount: "person.badge.minus"
        case .deleteAccount: "person.crop.circle.badge.minus"
        case .receipts: "checkmark.bubble"
        case .roomReceipts: "person.2"
        case .typing: "ellipsis.bubble"
        case .lastActive: "clock"
        case .strangerMessages: "questionmark.bubble"
        case .strangerCalls: "questionmark.video"
        case .contactsFirst: "person.badge.clock"
        case .synced(let device): device.symbol
        case .linkPreviews: "link"
        case .fileMetadata: "doc.badge.ellipsis"
        case .hideIP: "network.badge.shield.half.filled"
        case .profilePictures: "person.crop.circle"
        case .preserveHistory: "clock.arrow.circlepath"
        case .serverHistory: "server.rack"
        case .autolock: "timer"
        case .lockNow: "lock"
        case .biometry(let symbol): symbol
        case .muteAll(let muted): muted ? "bell.slash" : "bell"
        case .systemSettings: "gear"
        case .theme: "circle.lefthalf.filled"
        case .accent: "paintbrush"
        case .textSize: "textformat.size"
        case .autofocus: "character.cursor.ibeam"
        case .styling: "textformat"
        case .menuBar: "menubar.rectangle"
        case .autodownload: "square.and.arrow.down.on.square"
        case .files: "folder"
        case .wifi: "wifi"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .website: "globe"
        case .privacyPolicy: "hand.raised"
        case .openSource: "chevron.left.forwardslash.chevron.right"
        case .licenses: "doc.text"
        case .rate: "star"
        case .collectLogs: "doc.text"
        case .logs: "square.and.arrow.up"
        case .deleteLogs: "trash"
        case .server: "server.rack"
        }
    }

    var tint: Color {
        switch self {
        case .privacy, .visibility, .receipts, .roomReceipts, .typing, .lastActive, .synced, .privacyPolicy, .account, .addAccount, .status:
            Color(.systemBlue)

        case .security, .devices, .password, .storedPassword, .linkDevice, .autolock, .lockNow, .biometry, .sessions, .history, .power:
            Color(.systemGreen)

        case .notifications, .muteAll:
            Color(.systemRed)

        case .appearance, .folders, .theme, .accent, .textSize, .autofocus, .styling, .menuBar:
            Color(.systemIndigo)

        case .strangerMessages, .strangerCalls, .contactsFirst, .blocked:
            Color(.systemOrange)

        case .network, .linkPreviews, .fileMetadata, .hideIP, .profilePictures, .website, .wifi, .cellular, .openSource, .licenses:
            Color(.systemTeal)

        case .clearHistory, .removeAccount, .deleteAccount, .deleteLogs:
            Color(.systemRed)

        case .rate:
            Color(.systemYellow)

        case .storage, .debug, .backup, .capabilities, .preserveHistory, .serverHistory, .systemSettings, .autodownload, .files, .collectLogs, .logs, .server:
            Color(.systemGray)
        }
    }

    var tile: KitIconTile {
        KitIconTile(systemImage: symbol, tint: tint)
    }
}

/// A settings row that opens a page: its tile, its title, a value, the chevron.
struct SettingsLinkRow: View {
    let icon: SettingsIcon
    let title: String
    var value: String?
    var subtitle: String?
    let action: () -> Void

    var body: some View {
        KitNavigationRow(action: action) {
            KitRow(title: title, subtitle: subtitle, value: value, showsChevron: true, leading: { icon.tile }, trailing: { EmptyView() })
        }
    }
}

/// A settings row that leaves the app (a site, the system's settings): the arrow out in place of the chevron.
struct SettingsOutsideRow<Leading: View>: View {
    let title: String
    let action: () -> Void
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        KitNavigationRow(action: action) {
            KitRow(title: title, leading: leading) {
                Image(systemName: "arrow.up.forward")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHint(String(localized: "Settings.opensOutside", defaultValue: "Opens outside the app"))
    }
}

extension SettingsOutsideRow where Leading == KitIconTile {
    init(icon: SettingsIcon, title: String, action: @escaping () -> Void) {
        self.init(title: title, action: action, leading: { icon.tile })
    }
}

/// A settings switch: its tile, its title and a line under it when its effect needs saying.
struct SettingsToggleRow: View {
    let icon: SettingsIcon
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        KitToggleRow(title: title, subtitle: subtitle, systemImage: icon.symbol, tint: icon.tint, isOn: $isOn)
    }
}

/// A settings row that does something here, red when it destroys: the tile red on red for a destructive one.
struct SettingsActionRow: View {
    let icon: SettingsIcon
    let title: String
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        KitNavigationRow(action: action) {
            KitRow(title: title, titleColor: isDestructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main, leading: {
                KitIconTile(systemImage: icon.symbol, tint: isDestructive ? Color(.systemRed) : icon.tint)
            }, trailing: { EmptyView() })
        }
    }
}

/// An empty or waiting line in a section: grey words, or a spinner.
struct SettingsQuietRow: View {
    let text: String
    var isWorking = false

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            if isWorking {
                ProgressView()
            }
            Text(text)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }
}
