import SwiftfulRouting
import SwiftUI
import UIKit

enum SettingsPresentation: Equatable {
    case tab
    case welcome
    /// Pushed in the desktop layout's list pane, from the chat list's menu.
    case pane
}

struct SettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: SettingsViewModel

    let presentation: SettingsPresentation

    @State private var showsAddAccountDialog = false
    @State private var accountPendingDisable: BareJID?
    @State private var showsDeleteLogsAlert = false
    @State private var showsSupportAccountDialog = false
    @State private var sharePayload: SettingsSharePayload?
    @State private var isExportingLogs = false
    @State private var isDeletingLogs = false
    #if DEBUG
        @State private var pushDiagnostics: AppPushDiagnosticsSnapshot?
    #endif

    init(viewModel: SettingsViewModel, presentation: SettingsPresentation) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.presentation = presentation
    }

    var body: some View {
        Form {
            accountsSection
            globalSettingsSections
            #if DEBUG
                diagnosticsSection
                pushDiagnosticsSection
            #endif
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsMainTitle),
            subtitle: nil,
            leading: {
                if presentation != .tab {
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
        #if DEBUG
            .task {
                await refreshPushDiagnostics()
            }
        #endif
        .confirmationDialog(
            String(localized: .settingsAccountsNew),
            isPresented: $showsAddAccountDialog,
            titleVisibility: .visible
        ) {
            Button(String(localized: .settingsAccountsActionsLogin)) {
                showLogin()
            }
            Button(String(localized: "Welcome.Btn.linkDevice", defaultValue: "Link this device")) {
                router.showScreen(.sheet) { _ in
                    DeviceLinkScanSheet(env: env)
                }
            }
            Button(String(localized: "Welcome.Btn.sso", defaultValue: "Sign in via SSO")) {
                router.showScreen(.sheet) { _ in
                    SsoSignInSheet(env: env)
                }
            }
            Button(String(localized: .settingsAccountsActionsRegister)) {
                showRegistration()
            }
            Button(.globalCancel, role: .cancel) {}
        }
        // .confirmationDialog(
        //     String(localized:).Settings.Support.help,
        //     isPresented: $showsSupportAccountDialog,
        //     titleVisibility: .visible
        // ) {
        //     ForEach(supportAccounts) { account in
        //         Button(account.bareJID.rawValue) {
        //             showSupportChat(account)
        //         }
        //     }
        //     Button(String(localized:).Global.cancel, role: .cancel) {}
        // }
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
        } message: {
            Text(.settingsAccountsActionsAlertMessage)
        }
        .alert(
            String(localized: .settingsDiagnosticsDeleteLogs),
            isPresented: $showsDeleteLogsAlert
        ) {
            Button(.globalCancel, role: .cancel) {}
            Button(.settingsDiagnosticsDeleteLogs, role: .destructive) {
                Task {
                    await deleteLogs()
                }
            }
        } message: {
            Text(.settingsDiagnosticsDeleteConfirmation)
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
        .sheet(item: $sharePayload) { payload in
            SettingsActivityView(items: [payload.url])
        }
    }
}

private extension SettingsScreen {
    var accountsSection: some View {
        Section(String(localized: .settingsAccountsHeader)) {
            ForEach(viewModel.accounts) { account in
                SharedActionListRow(
                    iconType: .charCircle(account.record.bareJID),
                    text: account.record.bareJID.rawValue,
                    avatarLetterSource: account.nickname,
                    isTextPlaceholder: false,
                    controlType: .switcher(isOn: enabledBinding(for: account)),
                    action: {
                        showAccount(account.record)
                    },
                    iconOverlay: {
                        EmptyView()
                    },
                    subBlock: {
                        Text(account.connection.label(enabled: viewModel.isEnabled(account)))
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(account.connection.tint(enabled: viewModel.isEnabled(account)))
                            .lineLimit(1)
                    }
                )
                .disabled(viewModel.isChangingAccount)
            }

            SharedListAttributedRow(
                iconName: "person.badge.plus",
                title: String(localized: .settingsAccountsNew),
                actionIconType: .add,
                action: {
                    showsAddAccountDialog = true
                }
            )
            .disabled(viewModel.isChangingAccount)
        }
    }

    var globalSettingsSections: some View {
        Group {
            Section(String(localized: .settingsGeneralHeader)) {
                SharedListAttributedRow(
                    iconName: "lock",
                    title: String(localized: .settingsGeneralPrivacy),
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            PrivacySettingsScreen()
                        }
                    }
                )

                SharedListAttributedRow(
                    iconName: "lock.shield",
                    title: String(localized: .settingsGeneralSecurity),
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            SecuritySettingsScreen()
                        }
                    }
                )

                SharedListAttributedRow(
                    iconName: "apple.logo",
                    title: String(localized: .settingsGeneralIos),
                    actionIconType: .outside,
                    action: {
                        openURL(UIApplication.openSettingsURLString)
                    }
                )
            }

            Section(String(localized: .settingsPreferencesHeader)) {
                SharedListAttributedRow(
                    iconName: "paintpalette",
                    title: String(localized: .settingsPreferencesInterface),
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            InterfaceSettingsScreen()
                        }
                    }
                )
                SharedListAttributedRow(
                    iconName: "paperclip",
                    title: String(localized: .settingsPreferencesAttachments),
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            AttachmentsSettingsScreen()
                        }
                    }
                )
            }

            Section(String(localized: .settingsSupportHeader)) {
                SharedListAttributedRow(
                    iconName: "questionmark.circle",
                    title: String(localized: .settingsSupportHelp),
                    actionIconType: .app,
                    action: {
                        openURL(AppVersion.supportContactUrl)
                    }
                )
                .disabled(supportAccounts.isEmpty)
            }

            Section(
                header: Text(.settingsAboutHeader),
                footer: VStack(spacing: SharedStyle.Spacing.default) {
                    Text(AppVersion.version)
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, SharedStyle.Padding.small)
            ) {
                SharedListAttributedRow(
                    iconName: "app",
                    title: String(localized: .settingsAboutApplication),
                    actionIconType: .outside,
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

    var diagnosticsSection: some View {
        Section(String(localized: .settingsDiagnosticsHeader)) {
            SharedListAttributedRow(
                iconName: "square.and.arrow.up",
                title: String(localized: .settingsDiagnosticsShareLogs),
                role: .normal,
                actionIconType: .none,
                action: {
                    Task {
                        await shareLogs()
                    }
                }
            )
            .disabled(isDeletingLogs)
            SharedListAttributedRow(
                iconName: "trash",
                title: String(localized: .settingsDiagnosticsDeleteLogs),
                role: .destructive,
                actionIconType: .none,
                action: {
                    showsDeleteLogsAlert = true
                }
            )
            .disabled(isDeletingLogs)
        }
    }

    #if DEBUG
        var pushDiagnosticsSection: some View {
            Section("Push diagnostics") {
                if let pushDiagnostics {
                    pushDiagnosticRow("APNs environment (project)", pushDiagnostics.apsEnvironment)
                    pushDiagnosticRow("Path", pushDiagnostics.path)
                    pushDiagnosticRow("Notification authorization", pushDiagnostics.authorization)
                    pushDiagnosticRow("Alerts / sounds", "\(pushDiagnostics.alerts) / \(pushDiagnostics.sounds)")
                    pushDiagnosticRow("APNs token", pushDiagnostics.regularToken)
                    pushDiagnosticRow("PushKit token", pushDiagnostics.voIPToken)
                    pushDiagnosticRow("Service per account", pushDiagnostics.serviceJID)
                    pushDiagnosticRow("Push module (APNs token)", pushDiagnostics.pushModule)
                    pushDiagnosticRow("Push module (PushKit token)", pushDiagnostics.voipPushModule)
                    pushDiagnosticRow("Regular call-push", pushDiagnostics.regularCallPush)
                    pushDiagnosticRow("VoIP call-push", pushDiagnostics.voIPCallPush)
                    pushDiagnosticRow("Encryption key SHA-256", pushDiagnostics.publicKeyFingerprint)
                    pushDiagnosticRow("Last regular enable", pushDiagnostics.regularRegistration)
                    pushDiagnosticRow("Last VoIP enable", pushDiagnostics.voIPRegistration)
                    pushDiagnosticRow("Last NSE push", pushDiagnostics.regularPush)
                    pushDiagnosticRow("Last NSE decrypt", pushDiagnostics.regularDecrypt)
                    pushDiagnosticRow("Last VoIP push", pushDiagnostics.voIPPush)
                    pushDiagnosticRow("Last VoIP decrypt", pushDiagnostics.voIPDecrypt)
                    pushDiagnosticRow("Last CallKit report", pushDiagnostics.voIPCallKit)
                    pushDiagnosticRow("Last JMI", pushDiagnostics.voIPJMI)
                    pushDiagnosticRow("Last background wake", pushDiagnostics.wake)
                } else {
                    ProgressView()
                }

                Button {
                    Task {
                        await refreshPushDiagnostics()
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }

        func pushDiagnosticRow(_ title: String, _ value: String) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                Text(value)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        @MainActor
        func refreshPushDiagnostics() async {
            pushDiagnostics = await env.pushDiagnosticsSnapshot()
        }
    #endif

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

    var supportAccounts: [AccountRecord] {
        viewModel.accounts.compactMap { account in
            guard viewModel.isEnabled(account) else { return nil }
            return account.record
        }
    }

    func showAccount(_ account: AccountRecord) {
        router.showScreen(.push) { _ in
            AccountSettingsScreen(
                viewModel: AccountSettingsViewModel(appEnv: env, account: account)
            )
        }
    }

    func showLogin() {
        router.showScreen(.push) { _ in
            LoginScreen(
                viewModel: LoginViewModel(appEnv: env),
                onCompleted: { _ in
                    guard presentation != .welcome else { return }
                    router.dismissScreenStack()
                }
            )
        }
    }

    func showRegistration() {
        router.showScreen(.push) { _ in
            RegistrationScreen(
                viewModel: RegistrationViewModel(appEnv: env),
                onCompleted: { _ in
                    guard presentation != .welcome else { return }
                    router.dismissScreenStack()
                }
            )
        }
    }

    func openURL(_ value: String) {
        Task {
            guard let url = URL(string: value) else { return }
            await UIApplication.shared.open(url)
        }
    }

    @MainActor
    func shareLogs() async {
        guard !isExportingLogs else { return }
        isExportingLogs = true
        defer { isExportingLogs = false }

        do {
            guard let url = try await env.exportLogURL() else {
                router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsNoLogs)))
                return
            }
            sharePayload = SettingsSharePayload(url: url)
        } catch {
            router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsExportFailed)))
        }
    }

    @MainActor
    func deleteLogs() async {
        guard !isDeletingLogs else { return }
        isDeletingLogs = true
        defer { isDeletingLogs = false }

        do {
            try await env.clearLogs()
            router.showStatusToast(.normal(
                iconName: "trash",
                title: String(localized: .settingsDiagnosticsDeleteSuccess)
            ))
        } catch {
            router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsDeleteFailed)))
        }
    }
}

private struct SettingsSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct SettingsActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

extension XMPPConnectionState {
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

    func tint(enabled: Bool) -> Color {
        guard enabled else { return SharedStyle.Colors.Text.sub }

        switch self {
        case .ready:
            return .green

        case .failed:
            return .red

        case .stopped, .suspended:
            return SharedStyle.Colors.Text.sub

        default:
            return .orange
        }
    }
}
