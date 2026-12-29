import SwiftfulRouting
import SwiftUI
import UIKit

enum SettingsPresentation: Equatable {
    case tab
    case welcome
}

/// Settings' main page (settings categories note, 2026-12-02): the accounts, each its picture with the presence
/// mark, the name before @ and "@domain" under it, and its switch; one block of anotherim-js's categories, Privacy,
/// Security, Notifications, Appearance, Folders, Data and storage; About, its version under it copied by a tap; the Debug
/// switch and page. In the wide window a row opens its page in the pane and is marked while it is open.
struct SettingsScreen: View {
    @Environment(\.router) private var router
    @Environment(\.settingsPane) private var settingsPane
    @Environment(\.listTopRequests) private var listTopRequests
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: SettingsViewModel

    let presentation: SettingsPresentation
    /// the chat list, whose folders the Folders page changes; none before the first sign-in
    let chats: ChatsListViewModel?
    /// the Debug section's switch: off, nothing of the debugging tools shows
    @AppStorage("settings.debugTools") private var showsDebugTools = false

    @State private var accountPendingDisable: BareJID?

    private static let topID = "settings.top"

    init(viewModel: SettingsViewModel, presentation: SettingsPresentation, chats: ChatsListViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.presentation = presentation
        self.chats = chats
    }

    var body: some View {
        ScrollViewReader { proxy in
            KitForm {
                accountsSection
                    .id(Self.topID)
                categoriesSection
                aboutSection
                debugSection
            }
            .onChange(of: listTopRequests) {
                withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitBar(String(localized: .settingsMainTitle), leading: {
            if presentation == .welcome {
                KitBackButton { router.dismissScreen() }
            }
        })
        .task(id: env.accountsRevision) {
            await viewModel.activate()
        }
        .alert(
            String(localized: .settingsAccountsActionsAlertWarning),
            isPresented: Binding(get: { accountPendingDisable != nil }, set: { if !$0 { accountPendingDisable = nil } })
        ) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: .settingsAccountsActionsAlertDisable), role: .destructive) {
                guard let accountPendingDisable else { return }
                self.accountPendingDisable = nil
                Task { await viewModel.setEnabled(false, for: accountPendingDisable) }
            }
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

// MARK: - Sections

private extension SettingsScreen {
    var accountsSection: some View {
        KitSection(title: String(localized: .settingsAccountsHeader)) {
            ForEach(viewModel.accounts) { account in
                SettingsAccountRow(
                    account: account,
                    isEnabled: enabledBinding(for: account),
                    avatars: env.avatars,
                    onOpen: { showAccount(account.record) }
                )
                .allowsHitTesting(!viewModel.isChangingAccount)
                .paneRow(isOpen(.account(account.record.bareJID)))
            }
            SettingsActionRow(icon: .addAccount, title: String(localized: .settingsAccountsNew), action: showAddAccount)
                .allowsHitTesting(!viewModel.isChangingAccount)
        }
    }

    var categoriesSection: some View {
        Section {
            category(.privacy, icon: .privacy) { PrivacySettingsScreen(appEnv: env) }
            category(.security, icon: .security) { SecuritySettingsScreen() }
            notificationsCategory
            category(.appearance, icon: .appearance) { InterfaceSettingsScreen() }
            if let chats {
                category(.folders, icon: .folders) { ChatFoldersList(viewModel: chats, isPage: true) }
            }
            category(.storage, icon: .storage) { AttachmentsSettingsScreen() }
        }
    }

    func category(_ page: SettingsPage, icon: SettingsIcon, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        SettingsLinkRow(icon: icon, title: page.title) {
            show(page, content)
        }
        .paneRow(isOpen(page))
    }

    var notificationsCategory: some View {
        KitNavigationRow(action: { show(.notifications) { NotificationsSettingsScreen() } }, label: {
            KitRow(title: SettingsPage.notifications.title, showsChevron: true, leading: { SettingsIcon.notifications.tile }, trailing: {
                PushTroubleMark(troubles: env.pushTroubles, accounts: env.pushAccounts)
            })
        })
        .paneRow(isOpen(.notifications))
    }

    var aboutSection: some View {
        Section {
            SettingsOutsideRow(title: String(localized: "Settings.about.website", defaultValue: "Open another.im website"), action: {
                openURL(AppVersion.applicationUrlString)
            }, leading: {
                Image(.logo)
                    .resizable()
                    .scaledToFit()
                    .frame(width: SharedStyle.Fonts.element(SharedStyle.Size.tile), height: SharedStyle.Fonts.element(SharedStyle.Size.tile))
                    .accessibilityHidden(true)
            })
            SettingsOutsideRow(icon: .privacyPolicy, title: String(localized: .settingsAboutPrivacy)) {
                openURL(AppVersion.privacyPolicyUrlString)
            }
            SettingsOutsideRow(icon: .openSource, title: String(localized: .settingsAboutOpensource)) {
                openURL(AppVersion.openSourceUrlString)
            }
            category(.licenses, icon: .licenses) { LicensesScreen() }
            SettingsOutsideRow(icon: .rate, title: String(localized: .settingsAboutRate)) {
                openURL(AppVersion.appstoreReviewUrlString)
            }
        } header: {
            KitSectionTitle(text: String(localized: .settingsAboutHeader))
        } footer: {
            AppVersionRow()
        }
    }

    /// every debugging tool in one place, behind a switch that is off by default and kept
    var debugSection: some View {
        KitSection(title: String(localized: "Settings.debug.header", defaultValue: "Debug")) {
            SettingsToggleRow(icon: .debug, title: String(localized: "Settings.debug.toggle", defaultValue: "Debug tools"), isOn: Binding(
                get: { showsDebugTools },
                set: { on in
                    showsDebugTools = on
                    if !on { Task { await stopLogs() } }
                }
            ))
            if showsDebugTools {
                category(.debug, icon: .capabilities) {
                    DebugSettingsScreen(accounts: viewModel.accounts.map(\.record))
                }
            }
        }
    }

    /// Collect logs goes off with the tools, its files erased; its page left in the pane would turn it on again
    func stopLogs() async {
        if isOpen(.debug) { settingsPane?.close() }
        do {
            try await env.logStore.setOn(false)
        } catch {
            router.showStatusToast(.warning(title: XMPPError.from(error).message))
        }
    }

    func enabledBinding(for account: SettingsAccountState) -> Binding<Bool> {
        Binding(
            get: { viewModel.isEnabled(account) },
            set: { enabled in
                if !enabled, viewModel.isLastEnabled(account) {
                    accountPendingDisable = account.id
                } else {
                    Task { await viewModel.setEnabled(enabled, for: account.id) }
                }
            }
        )
    }

    func showAccount(_ account: AccountRecord) {
        show(.account(account.bareJID)) {
            AccountSettingsScreen(viewModel: AccountSettingsViewModel(appEnv: env, account: account))
        }
    }

    func show(_ page: SettingsPage, @ViewBuilder _ content: @escaping () -> some View) {
        if let settingsPane {
            settingsPane.show(page, content)
        } else {
            router.showScreen(.push) { _ in content() }
        }
    }

    func isOpen(_ page: SettingsPage) -> Bool {
        settingsPane?.page == page
    }

    /// the sign-in as a sheet (web's add-account sheet), closing by itself once the account connected
    func showAddAccount() {
        router.showScreen(.sheet, onDismiss: { Task { await env.askFolderSync() } }, destination: { _ in
            SignInScreen(model: SignInModel(env: env, context: .addAccount))
                .environmentObject(env)
        })
    }

    func openURL(_ value: String) {
        Task {
            guard let url = URL(string: value) else { return }
            await UIApplication.shared.open(url)
        }
    }
}

/// An account's row (sections and account row note, 2026-11-18): its picture, grey while it is off, with the
/// presence mark (green there, orange on its way, red failed); the name before @, under it "@domain", or what it is
/// doing while unsettled, red when it failed; its switch, or without it the chevron. The row opens the account's page.
struct SettingsAccountRow: View {
    let account: SettingsAccountState
    @Binding var isEnabled: Bool
    let avatars: AvatarService
    var hasSwitch = true
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Button(action: onOpen) {
                HStack(spacing: SharedStyle.Space.x12) {
                    KitAvatar(avatars: avatars, jid: account.record.bareJID, account: account.record.bareJID, size: .small, name: account.nickname)
                        .grayscale(isEnabled ? 0 : 1)
                        .opacity(isEnabled ? 1 : 0.6)
                        .overlay(alignment: .bottomTrailing) {
                            if let mark = account.connection.mark(enabled: isEnabled) {
                                Circle()
                                    .fill(mark)
                                    .frame(width: SharedStyle.Space.x12, height: SharedStyle.Space.x12)
                                    .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                                    .offset(x: SharedStyle.Space.x2, y: SharedStyle.Space.x2)
                            }
                        }
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                        Text(account.record.bareJID.localpart ?? account.record.bareJID.rawValue)
                            .font(SharedStyle.Fonts.body)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                        line
                            .font(SharedStyle.Fonts.subheadline)
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !hasSwitch {
                        Image(systemName: "chevron.right")
                            .font(SharedStyle.Fonts.footnote.weight(.semibold))
                            .foregroundStyle(Color(.tertiaryLabel))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            if hasSwitch {
                Toggle(String(localized: "Settings.Account.enabled", defaultValue: "Enabled"), isOn: $isEnabled)
                    .labelsHidden()
            }
        }
        .frame(minHeight: SharedStyle.Size.hitTarget)
        // the words sit inside the button, where the list does not look for them
        .alignmentGuide(.listRowSeparatorLeading) { _ in
            SharedStyle.Fonts.element(SharedListRowIconSize.small.size) + SharedStyle.Space.x12
        }
    }

    private var line: Text {
        if isEnabled, account.connection.isUnsettled {
            return Text(account.connection.label)
                .foregroundStyle(account.connection.isFailed ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
        }
        return Text(verbatim: "@" + account.record.bareJID.domain)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }
}

extension XMPPConnectionState {
    var label: String {
        switch self {
        case .stopped: String(localized: .settingsAccountsStatusOffline)
        case .connecting: String(localized: .settingsAccountsStatusConnecting)
        case .authenticating: String(localized: .settingsAccountsStatusAuthenticating)
        case .synchronizing: String(localized: .settingsAccountsStatusSynchronizing)
        case .ready: String(localized: .settingsAccountsStatusOnline)
        case .suspended: String(localized: .settingsAccountsStatusSuspended)
        case .reconnecting: String(localized: .settingsAccountsStatusReconnecting)
        case .failed: String(localized: .settingsAccountsStatusFailed)
        }
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    /// neither there nor at rest: on its way, or failed
    var isUnsettled: Bool {
        switch self {
        case .ready, .stopped, .suspended: false
        default: true
        }
    }

    /// the mark on an account's picture: green there, orange on its way, red failed; none off or at rest
    func mark(enabled: Bool) -> Color? {
        guard enabled else { return nil }
        switch self {
        case .ready: return SharedStyle.Colors.Status.green
        case .failed: return SharedStyle.Colors.Status.red
        case .stopped, .suspended: return nil
        default: return SharedStyle.Colors.Status.orange
        }
    }
}

/// Notifications (settings categories note, 2026-12-02): Mute all chats on this device, for one chat's spans or
/// Unmute all while it holds, and the system's settings for the app.
struct NotificationsSettingsScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        KitForm {
            PushTroubleSection(troubles: env.pushTroubles, accounts: env.pushAccounts)
            Section {
                muteAllRow
                SettingsOutsideRow(icon: .systemSettings, title: String(localized: .settingsGeneralIos)) {
                    if let url = UIApplication.settingsURL() {
                        Task { await UIApplication.shared.open(url) }
                    }
                }
            }
        }
        .settingsPage(SettingsPage.notifications.title)
    }

    private var muteAllEntries: [KitMenuEntry] {
        if env.isAllMuted {
            return [.item(KitMenuItem(id: "unmute", title: String(localized: "Settings.General.unmuteAll", defaultValue: "Unmute all chats"), systemImage: "bell") {
                env.setMuteAll(nil)
            })]
        }
        return MuteChoice.all.map { choice in
            .item(KitMenuItem(id: "mute." + choice.id, title: choice.title) { env.setMuteAll(choice) })
        }
    }

    private var muteAllRow: some View {
        KitMenuButton(entries: { muteAllEntries }, identifier: "settings.muteAll", label: {
            // read again each minute, so a span that ran out shows Off
            TimelineView(.everyMinute) { _ in
                KitRow(
                    title: String(localized: "Settings.General.muteAll", defaultValue: "Mute all chats"),
                    value: muteAllStatus,
                    leading: { SettingsIcon.muteAll(env.isAllMuted).tile },
                    trailing: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(SharedStyle.Fonts.footnote.weight(.semibold))
                            .foregroundStyle(Color(.tertiaryLabel))
                            .accessibilityHidden(true)
                    }
                )
            }
        })
    }

    /// Off, for ever, or until when: today's time alone, a later day's date too
    private var muteAllStatus: String {
        guard env.isAllMuted else {
            return String(localized: "Settings.General.muteAll.off", defaultValue: "Off")
        }
        guard let until = env.allMutedUntil else {
            return String(localized: "Chat.mute.forever", defaultValue: "Forever")
        }
        let time = Calendar.current.isDateInToday(until)
            ? until.formatted(date: .omitted, time: .shortened)
            : until.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Settings.General.muteAll.until", defaultValue: "Until \(time)")
    }
}
