import SwiftfulRouting
import SwiftUI
import UIKit

enum SettingsPresentation: Equatable {
    case tab
    case welcome
}

struct SettingsScreen: View {
    @Environment(\.router) private var router
    @Environment(\.settingsPane) private var settingsPane
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.listTopRequests) private var listTopRequests
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: SettingsViewModel

    let presentation: SettingsPresentation
    /// The Debug section's switch: off, nothing of the debugging tools shows.
    @AppStorage("settings.debugTools") private var showsDebugTools = false

    @State private var accountPendingDisable: BareJID?

    init(viewModel: SettingsViewModel, presentation: SettingsPresentation) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.presentation = presentation
    }

    var body: some View {
        Form {
            accountsSection
            globalSettingsSections
            debugSection
        }
        .formScrollsToTop(on: listTopRequests)
        .contentMargins(.top, isWideWindow ? SharedStyle.Space.x16 : nil, for: .scrollContent)
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsMainTitle),
            subtitle: nil,
            leading: {
                if presentation == .welcome {
                    SharedTopBarButton(
                        image: Image(systemName: "chevron.left"),
                        action: {
                            router.dismissScreen()
                        }
                    )
                }
            }
        )
        .task(id: env.accountsRevision) {
            await viewModel.activate()
        }
        .alert(
            String(localized: .settingsAccountsActionsAlertWarning),
            isPresented: Binding(
                get: { accountPendingDisable != nil },
                set: { if !$0 { accountPendingDisable = nil } }
            )
        ) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: .settingsAccountsActionsAlertDisable), role: .destructive) {
                guard let accountPendingDisable else { return }
                self.accountPendingDisable = nil
                Task {
                    await viewModel.setEnabled(false, for: accountPendingDisable)
                }
            }
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

private extension SettingsScreen {
    /// Under an account's name: its server; what it is doing while it is
    /// not there yet, and why in red when it failed. Whether it is on, the
    /// switch says; that it is there, the mark on its picture.
    func accountLine(_ account: SettingsAccountState) -> Text {
        let enabled = viewModel.isEnabled(account)
        if enabled, account.connection.isUnsettled {
            return Text(account.connection.label(enabled: true))
                .foregroundStyle(account.connection.isFailed ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
        }
        return Text(verbatim: "@" + account.record.bareJID.domain)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }

    var accountsSection: some View {
        SharedSection {
            ForEach(viewModel.accounts) { account in
                AccountPicture(avatars: env.avatars, jid: account.record.bareJID) { iconType in
                    SharedActionListRow(
                        iconType: iconType,
                        text: account.record.bareJID.localpart ?? account.record.bareJID.rawValue,
                        avatarLetterSource: account.nickname,
                        isTextPlaceholder: false,
                        isIconGrey: !viewModel.isEnabled(account),
                        controlType: .switcher(isOn: enabledBinding(for: account)),
                        action: {
                            showAccount(account.record)
                        },
                        iconOverlay: {
                            if let mark = account.connection.mark(enabled: viewModel.isEnabled(account)) {
                                Circle()
                                    .fill(mark)
                                    .frame(width: 10, height: 10)
                                    .overlay {
                                        Circle()
                                            .stroke(SharedStyle.Colors.Background.light, lineWidth: 2)
                                    }
                            }
                        },
                        subBlock: {
                            accountLine(account)
                                .font(SharedStyle.Fonts.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    )
                }
                .allowsHitTesting(!viewModel.isChangingAccount)
                .paneRow(isOpen(.account(account.record.bareJID)))
            }

            SharedListAttributedRow(
                iconName: "person.badge.plus",
                title: String(localized: .settingsAccountsNew),
                actionIconType: .add,
                action: {
                    showAddAccount()
                }
            )
            .allowsHitTesting(!viewModel.isChangingAccount)
        } header: {
            Text(String(localized: .settingsAccountsHeader))
                .modifier(WideSectionHeader())
        }
    }

    var globalSettingsSections: some View {
        Group {
            SharedSection {
                SharedListAttributedRow(
                    iconName: "lock",
                    title: String(localized: .settingsGeneralPrivacy),
                    actionIconType: .app,
                    action: {
                        show(.privacy) {
                            PrivacySettingsScreen(appEnv: env)
                        }
                    }
                )
                .paneRow(isOpen(.privacy))

                SharedListAttributedRow(
                    iconName: "lock.shield",
                    title: String(localized: .settingsGeneralSecurity),
                    actionIconType: .app,
                    action: {
                        show(.security) {
                            SecuritySettingsScreen()
                        }
                    }
                )
                .paneRow(isOpen(.security))

                muteAllRow

                #if targetEnvironment(macCatalyst)
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "menubar.rectangle") },
                    title: String(localized: "Settings.General.menuBarIcon", defaultValue: "Show icon in the menu bar"),
                    trailingItem: {
                        Toggle("", isOn: Binding(get: { env.showsMenuBarIcon }, set: { env.setMenuBarIconShown($0) }))
                            .labelsHidden()
                            .tint(SharedStyle.Colors.Elements.active)
                    }
                )
                #endif

                SharedListAttributedRow(
                    iconName: "apple.logo",
                    title: String(localized: .settingsGeneralIos),
                    actionIconType: .outside,
                    action: {
                        if let url = UIApplication.settingsURL() {
                            openURL(url.absoluteString)
                        }
                    }
                )
            } header: {
                Text(String(localized: .settingsGeneralHeader))
                    .modifier(WideSectionHeader())
            }

            SharedSection {
                SharedListAttributedRow(
                    iconName: "paintpalette",
                    title: String(localized: .settingsPreferencesInterface),
                    actionIconType: .app,
                    action: {
                        show(.interface) {
                            InterfaceSettingsScreen()
                        }
                    }
                )
                .paneRow(isOpen(.interface))
                SharedListAttributedRow(
                    iconName: "paperclip",
                    title: String(localized: .settingsPreferencesAttachments),
                    actionIconType: .app,
                    action: {
                        show(.attachments) {
                            AttachmentsSettingsScreen()
                        }
                    }
                )
                .paneRow(isOpen(.attachments))
            } header: {
                Text(String(localized: .settingsPreferencesHeader))
                    .modifier(WideSectionHeader())
            }

            SharedSection(
                header: Text(.settingsAboutHeader)
                    .modifier(WideSectionHeader()),
                footer: Button {
                    UIPasteboard.general.string = AppVersion.report
                    router.showStatusToast(.normal(
                        iconName: "doc.on.doc",
                        title: String(localized: "Settings.about.versionCopied", defaultValue: "Copied")
                    ))
                } label: {
                    Text(verbatim: "\(AppVersion.version)\n\(AppVersion.tacky)")
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Settings.about.versionCopyHint", defaultValue: "Copies the version"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, SharedStyle.Space.x8)
            ) {
                SharedListAttributedRow(
                    leadingItem: {
                        Image("logo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 24, height: 24)
                    },
                    title: String(localized: "Settings.about.website", defaultValue: "Open another.im website"),
                    trailingItem: { SharedSettingsAccessoryItem(type: .outside) },
                    action: {
                        openURL(AppVersion.applicationUrlString)
                    }
                )
                SharedListAttributedRow(
                    iconName: "hand.raised",
                    title: String(localized: .settingsAboutPrivacy),
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.privacyPolicyUrlString)
                    }
                )

                SharedListAttributedRow(
                    iconName: "ellipsis.curlybraces",
                    title: String(localized: .settingsAboutOpensource),
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.openSourceUrlString)
                    }
                )

                SharedListAttributedRow(
                    iconName: "star",
                    title: String(localized: .settingsAboutRate),
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.appstoreReviewUrlString)
                    }
                )
            }
        }
    }

    /// Every debugging tool in one place (the user, 2026-11-10: "put all
    /// debug info into one category ... it may be enabled or disabled"): a
    /// switch, off by default and kept, and while it is on the Debug page.
    var debugSection: some View {
        SharedSection {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "ladybug")
                },
                title: String(localized: "Settings.debug.toggle", defaultValue: "Debug tools"),
                trailingItem: {
                    Toggle("", isOn: $showsDebugTools)
                        .labelsHidden()
                        .tint(SharedStyle.Colors.Elements.active)
                }
            )
            if showsDebugTools {
                SharedListAttributedRow(
                    iconName: "wrench.and.screwdriver",
                    title: String(localized: "Settings.debug.open", defaultValue: "Debug"),
                    actionIconType: .app,
                    action: {
                        show(.debug) {
                            DebugSettingsScreen(accounts: viewModel.accounts.map(\.record))
                        }
                    }
                )
                .paneRow(isOpen(.debug))
            }
        } header: {
            Text(String(localized: "Settings.debug.header", defaultValue: "Debug"))
                .modifier(WideSectionHeader())
        }
    }

    func enabledBinding(for account: SettingsAccountState) -> Binding<Bool> {
        Binding(
            get: {
                viewModel.isEnabled(account)
            },
            set: { enabled in
                if !enabled, viewModel.isLastEnabled(account) {
                    accountPendingDisable = account.id
                } else {
                    Task {
                        await viewModel.setEnabled(enabled, for: account.id)
                    }
                }
            }
        )
    }

    func showAccount(_ account: AccountRecord) {
        show(.account(account.bareJID)) {
            AccountSettingsScreen(
                viewModel: AccountSettingsViewModel(appEnv: env, account: account)
            )
        }
    }

    func show(_ page: SettingsPage, @ViewBuilder _ content: @escaping () -> some View) {
        if let settingsPane {
            settingsPane.show(page, content)
        } else {
            router.showScreen(.push) { _ in
                content()
            }
        }
    }

    /// The section open in the wide window's pane.
    func isOpen(_ page: SettingsPage) -> Bool {
        settingsPane?.page == page
    }

    /// The sign-in as a sheet, web's add-account sheet (`views/add-account.ts`):
    /// the same menu as the welcome's, without the QR code or the restore,
    /// closing by itself once the account connected.
    func showAddAccount() {
        router.showScreen(.sheet) { _ in
            SignInScreen(model: SignInModel(env: env, context: .addAccount))
                .environmentObject(env)
        }
    }

    /// Mute all: every chat's notice silent on this device, for the same
    /// spans as one chat's Mute, or Unmute all while it holds.
    var muteAllRow: some View {
        Menu {
            if env.isAllMuted {
                Button(
                    String(localized: "Settings.General.unmuteAll", defaultValue: "Unmute all chats"),
                    systemImage: "bell"
                ) {
                    env.setMuteAll(nil)
                }
            } else {
                ForEach(MuteChoice.all) { choice in
                    Button(choice.title) {
                        env.setMuteAll(choice)
                    }
                }
            }
        } label: {
            // Read again each minute, so a span that ran out shows Off.
            TimelineView(.everyMinute) { _ in
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: env.isAllMuted ? "bell.slash" : "bell") },
                    title: String(localized: "Settings.General.muteAll", defaultValue: "Mute all chats"),
                    trailingItem: {
                        Text(muteAllStatus)
                            .font(SharedStyle.Fonts.callout)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.muteAll")
    }

    /// Off, for ever, or until when: today's time alone, a later day's date too.
    var muteAllStatus: String {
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

    func openURL(_ value: String) {
        Task {
            guard let url = URL(string: value) else { return }
            await UIApplication.shared.open(url)
        }
    }
}

private extension XMPPConnectionState {
    func label(enabled: Bool) -> String {
        guard enabled else { return String(localized: .settingsAccountsStatusDisabled) }

        switch self {
        case .stopped:
            return String(localized: .settingsAccountsStatusOffline)

        case .connecting:
            return String(localized: .settingsAccountsStatusConnecting)

        case .authenticating:
            return String(localized: .settingsAccountsStatusAuthenticating)

        case .synchronizing:
            return String(localized: .settingsAccountsStatusSynchronizing)

        case .ready:
            return String(localized: .settingsAccountsStatusOnline)

        case .suspended:
            return String(localized: .settingsAccountsStatusSuspended)

        case .reconnecting:
            return String(localized: .settingsAccountsStatusReconnecting)

        case .failed:
            return String(localized: .settingsAccountsStatusFailed)
        }
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    /// Neither there nor at rest: on its way, or failed.
    var isUnsettled: Bool {
        switch self {
        case .ready, .stopped, .suspended: false
        default: true
        }
    }

    /// The mark on an account's picture: green there, orange on its way, red failed; none off or at rest.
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

private struct WideSectionHeader: ViewModifier {
    @Environment(\.isWideWindow) private var isWideWindow

    func body(content: Content) -> some View {
        if isWideWindow {
            content.listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: SharedStyle.Space.x8, trailing: 0))
        } else {
            content
        }
    }
}

private struct AccountPicture<Content: View>: View {
    let avatars: AvatarService
    @ObservedObject private var slot: AvatarSlot
    let content: (SharedListRowIconType) -> Content

    init(avatars: AvatarService, jid: BareJID, @ViewBuilder content: @escaping (SharedListRowIconType) -> Content) {
        self.avatars = avatars
        _slot = ObservedObject(wrappedValue: avatars.slot(for: jid, account: jid))
        self.content = content
    }

    var body: some View {
        content(slot.iconType)
            .task(id: slot.jid) {
                await avatars.watch(slot.jid, account: slot.jid)
            }
    }
}
