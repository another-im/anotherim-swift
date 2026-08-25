import SwiftfulRouting
import SwiftUI
import UIKit

enum SettingsPresentation: Equatable {
    case tab
    case welcome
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

    init(viewModel: SettingsViewModel, presentation: SettingsPresentation) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.presentation = presentation
    }

    var body: some View {
        Form {
            accountsSection
            globalSettingsSections
            diagnosticsSection
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.Main.title,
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
        .confirmationDialog(
            L10n.Settings.Accounts.new,
            isPresented: $showsAddAccountDialog,
            titleVisibility: .visible
        ) {
            Button(L10n.Settings.Accounts.Actions.login) {
                showLogin()
            }
            Button(L10n.Settings.Accounts.Actions.register) {
                showRegistration()
            }
            Button(L10n.Global.cancel, role: .cancel) {}
        }
        .confirmationDialog(
            L10n.Settings.Support.help,
            isPresented: $showsSupportAccountDialog,
            titleVisibility: .visible
        ) {
            ForEach(supportAccounts) { account in
                Button(account.bareJID.rawValue) {
                    showSupportChat(account)
                }
            }
            Button(L10n.Global.cancel, role: .cancel) {}
        }
        .alert(
            L10n.Settings.Accounts.Actions.Alert.warning,
            isPresented: Binding(
                get: { accountPendingDisable != nil },
                set: { if !$0 { accountPendingDisable = nil } }
            )
        ) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Settings.Accounts.Actions.Alert.disable, role: .destructive) {
                guard let accountPendingDisable else { return }
                self.accountPendingDisable = nil
                Task {
                    await viewModel.setEnabled(false, for: accountPendingDisable)
                }
            }
        } message: {
            Text(L10n.Settings.Accounts.Actions.Alert.message)
        }
        .alert(
            L10n.Settings.Diagnostics.deleteLogs,
            isPresented: $showsDeleteLogsAlert
        ) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Settings.Diagnostics.deleteLogs, role: .destructive) {
                Task {
                    await deleteLogs()
                }
            }
        } message: {
            Text(L10n.Settings.Diagnostics.deleteConfirmation)
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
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
        Section(L10n.Settings.Accounts.header) {
            ForEach(viewModel.accounts) { account in
                SharedActionListRow(
                    iconType: .charCircle(account.record.bareJID.rawValue),
                    text: account.record.bareJID.rawValue,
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
                            .font(.body3)
                            .foregroundStyle(account.connection.tint(enabled: viewModel.isEnabled(account)))
                            .lineLimit(1)
                    }
                )
                .disabled(viewModel.isChangingAccount)
            }

            SharedListAttributedRow(
                iconName: "person.badge.plus",
                title: L10n.Settings.Accounts.new,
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
            Section(L10n.Settings.General.header) {
                SharedListAttributedRow(
                    iconName: "shield",
                    title: L10n.Settings.General.security,
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            SecuritySettingsScreen(
                                appEnv: env,
                                settingsViewModel: viewModel
                            )
                        }
                    }
                )
                SharedListAttributedRow(
                    iconName: "lock",
                    title: L10n.Settings.General.privacy,
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            PrivacySettingsScreen()
                        }
                    }
                )

                SharedListAttributedRow(
                    iconName: "apple.logo",
                    title: L10n.Settings.General.ios,
                    actionIconType: .outside,
                    action: {
                        openURL(UIApplication.openSettingsURLString)
                    }
                )
            }

            Section(L10n.Settings.Preferences.header) {
                SharedListAttributedRow(
                    iconName: "paintpalette",
                    title: L10n.Settings.Preferences.interface,
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            InterfaceSettingsScreen()
                        }
                    }
                )
                SharedListAttributedRow(
                    iconName: "paperclip",
                    title: L10n.Settings.Preferences.attachments,
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            AttachmentsSettingsScreen()
                        }
                    }
                )
            }

            Section(L10n.Settings.Support.header) {
                SharedListAttributedRow(
                    iconName: "questionmark.circle",
                    title: L10n.Settings.Support.help,
                    actionIconType: .app,
                    action: {
                        requestSupportChat()
                    }
                )
                .disabled(supportAccounts.isEmpty)
            }

            Section(
                header: Text(L10n.Settings.About.header),
                footer: VStack(spacing: UIConstants.Spacing.default) {
                    Text(AppVersion.version)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, UIConstants.Padding.small)
            ) {
                SharedListAttributedRow(
                    iconName: "app",
                    title: L10n.Settings.About.application,
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.applicationUrlString)
                    }
                )
                SharedListAttributedRow(
                    iconName: "hand.raised",
                    title: L10n.Settings.About.privacy,
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.privacyPolicyUrlString)
                    }
                )

                SharedListAttributedRow(
                    iconName: "ellipsis.curlybraces",
                    title: L10n.Settings.About.opensource,
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.openSourceUrlString)
                    }
                )

                SharedListAttributedRow(
                    iconName: "star",
                    title: L10n.Settings.About.rate,
                    actionIconType: .outside,
                    action: {
                        openURL(AppVersion.appstoreReviewUrlString)
                    }
                )
            }
        }
    }

    var diagnosticsSection: some View {
        Section(L10n.Settings.Diagnostics.header) {
            SharedListAttributedRow(
                iconName: "square.and.arrow.up",
                title: L10n.Settings.Diagnostics.shareLogs,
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
                title: L10n.Settings.Diagnostics.deleteLogs,
                role: .destructive,
                actionIconType: .none,
                action: {
                    showsDeleteLogsAlert = true
                }
            )
            .disabled(isDeletingLogs)
            SharedListAttributedRow(
                iconName: "lock.fill",
                title: L10n.Settings.lock,
                role: .destructive,
                actionIconType: .none,
                action: {
                    Task {
                        await env.lock()
                    }
                }
            )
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

    var supportAccounts: [AccountRecord] {
        viewModel.accounts.compactMap { account in
            guard viewModel.isEnabled(account) else { return nil }
            return account.record
        }
    }

    func requestSupportChat() {
        guard let account = supportAccounts.first else { return }
        if supportAccounts.count == 1 {
            showSupportChat(account)
        } else {
            showsSupportAccountDialog = true
        }
    }

    func showSupportChat(_ account: AccountRecord) {
        guard let peerJID = try? BareJID(AppVersion.supportConversationId) else { return }

        router.showScreen(.push) { _ in
            ChatScreen(viewModel: .init(
                appEnv: env,
                owner: account.bareJID,
                chat: .empty(peerJID: peerJID),
                displayName: L10n.Settings.Support.help
            ))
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
                    guard presentation == .tab else { return }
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
                    guard presentation == .tab else { return }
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
                router.showStatusToast(.warning(title: L10n.Settings.Diagnostics.noLogs))
                return
            }
            sharePayload = SettingsSharePayload(url: url)
        } catch {
            router.showStatusToast(.warning(title: L10n.Settings.Diagnostics.exportFailed))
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
                title: L10n.Settings.Diagnostics.deleteSuccess
            ))
        } catch {
            router.showStatusToast(.warning(title: L10n.Settings.Diagnostics.deleteFailed))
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

private extension XMPPConnectionState {
    func label(enabled: Bool) -> String {
        guard enabled else { return L10n.Settings.Accounts.Status.disabled }

        switch self {
        case .stopped:
            return L10n.Settings.Accounts.Status.offline

        case .connecting:
            return L10n.Settings.Accounts.Status.connecting

        case .authenticating:
            return L10n.Settings.Accounts.Status.authenticating

        case .sessionReady, .synchronizing:
            return L10n.Settings.Accounts.Status.synchronizing

        case .ready:
            return L10n.Settings.Accounts.Status.online

        case .disconnecting:
            return L10n.Settings.Accounts.Status.offline

        case .suspended:
            return L10n.Settings.Accounts.Status.suspended

        case .reconnecting:
            return L10n.Settings.Accounts.Status.reconnecting

        case .failed:
            return L10n.Settings.Accounts.Status.failed
        }
    }

    func tint(enabled: Bool) -> Color {
        guard enabled else { return Color.Material.Text.sub }

        switch self {
        case .ready:
            return .green

        case .failed:
            return .red

        case .stopped, .suspended:
            return Color.Material.Text.sub

        default:
            return .orange
        }
    }
}
