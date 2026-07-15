import AnotherXMPPC
import PhotosUI
import SwiftUI
import UIKit

struct SettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: SettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var accountPendingRemoval: AccountRecord?

    init(viewModel: SettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            accountsSection
            profileSection
            encryptionSection
            existingSettingsSections
            diagnosticsSection

            Section {
                Button("Lock", role: .destructive) {
                    Task {
                        await env.lock()
                    }
                }
            }
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.Main.title,
            subtitle: nil
        )
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                await importAvatar(item)
            }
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
        .alert(
            "Remove account?",
            isPresented: Binding(
                get: { accountPendingRemoval != nil },
                set: { if !$0 { accountPendingRemoval = nil } }
            )
        ) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Global.ok, role: .destructive) {
                guard let accountPendingRemoval else { return }
                Task {
                    await viewModel.removeAccount(accountPendingRemoval)
                    self.accountPendingRemoval = nil
                }
            }
        } message: {
            Text(accountPendingRemoval?.bareJID.rawValue ?? "")
        }
    }

    private var accountsSection: some View {
        Section(L10n.Settings.Accounts.manage) {
            ForEach(viewModel.accounts) { account in
                HStack(spacing: UIConstants.Spacing.default) {
                    Button {
                        Task {
                            await viewModel.selectAccount(account.record.bareJID)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(account.record.bareJID.rawValue)
                                .foregroundStyle(Color.Material.Text.main)
                            Text(account.connection.label)
                                .font(.body3)
                                .foregroundStyle(account.connection.tint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    Toggle("", isOn: Binding(
                        get: { account.record.enabled },
                        set: { enabled in
                            Task {
                                await viewModel.setEnabled(
                                    enabled,
                                    for: account.record.bareJID
                                )
                            }
                        }
                    ))
                    .labelsHidden()
                    .disabled(viewModel.isWorking)

                    Button(role: .destructive) {
                        accountPendingRemoval = account.record
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .disabled(viewModel.isWorking)
                }
            }
        }
    }

    @ViewBuilder
    private var profileSection: some View {
        if let selectedAccount = viewModel.selectedAccount {
            Section(L10n.Settings.Profile.edit) {
                HStack {
                    Spacer()
                    profileAvatar(selectedAccount)
                    Spacer()
                }
                .listRowBackground(Color.clear)

                TextField("Full name", text: $viewModel.fullName)
                    .textInputAutocapitalization(.words)

                TextField("Nickname", text: $viewModel.nickname)
                    .textInputAutocapitalization(.words)

                PhotosPicker(
                    selection: $selectedPhoto,
                    matching: .images
                ) {
                    Label("Set avatar", systemImage: "photo")
                }
                .disabled(viewModel.isWorking)

                if viewModel.avatar != nil {
                    Button("Clear avatar", role: .destructive) {
                        Task {
                            await viewModel.clearAvatar()
                        }
                    }
                    .disabled(viewModel.isWorking)
                }

                Button(L10n.Global.save) {
                    Task {
                        await viewModel.saveProfile()
                    }
                }
                .disabled(viewModel.isWorking)
            }
        }
    }

    @ViewBuilder
    private var encryptionSection: some View {
        if viewModel.selectedAccount != nil {
            VStack {
                Text("Encryption")
                Section {
                    Picker("Default chat policy", selection: Binding(
                        get: { viewModel.omemoGlobalPolicy },
                        set: { policy in
                            Task {
                                await viewModel.setOMEMOGlobalPolicy(policy)
                            }
                        }
                    )) {
                        ForEach(OMEMOPolicy.allCases) { policy in
                            Text(policy.title).tag(policy)
                        }
                    }
                    .disabled(viewModel.isWorking)
                } footer: {
                    Text("Require encrypted blocks sending until an OMEMO 1 or OMEMO 2 session is ready.")
                }
            }
        }
    }

    private func profileAvatar(_ account: BareJID) -> some View {
        VStack(spacing: UIConstants.Spacing.default) {
            SharedAvatarView(
                iconType: avatarIcon(account),
                iconSize: .large
            )

            Button {
                UIPasteboard.general.string = account.rawValue
                router.showStatusToast(.normal(
                    iconName: "document.on.document",
                    title: L10n.Settings.Profile.CopyJid.confirmation
                ))
            } label: {
                HStack(spacing: UIConstants.Spacing.default) {
                    Text(account.rawValue)
                        .foregroundStyle(Color.Material.Text.sub)
                    Image(systemName: "document.on.document")
                        .foregroundStyle(Color.Material.Elements.active)
                }
                .font(.body3)
            }
        }
    }

    private var existingSettingsSections: some View {
        Group {
            Section(L10n.Settings.General.header) {
                SharedListAttributedRow(
                    iconName: "shield",
                    title: L10n.Settings.General.security,
                    actionIconType: .appWithWarning
                ) {
                    router.showScreen(.push) { _ in
                        Text("Under construction")
                    }
                }

                SharedListAttributedRow(
                    iconName: "lock",
                    title: L10n.Settings.General.privacy,
                    actionIconType: .app
                ) {
                    router.showScreen(.push) { _ in
                        Text("Under construction")
                    }
                }

                SharedListAttributedRow(
                    iconName: "apple.logo",
                    title: L10n.Settings.General.ios,
                    actionIconType: .outside
                ) {
                    openURL(UIApplication.openSettingsURLString)
                }
            }

            Section(L10n.Settings.Preferences.header) {
                SharedListAttributedRow(
                    iconName: "paintpalette",
                    title: L10n.Settings.Preferences.interface,
                    actionIconType: .app
                ) {
                    router.showScreen(.push) { _ in
                        Text("Under construction")
                    }
                }

                #if false
                    // TODO: Restore after pure-C XEP-0357 and attachment integration.
                    SharedListAttributedRow(
                        iconName: "bell",
                        title: L10n.Settings.Preferences.notifications,
                        actionIconType: .app
                    ) {}
                    SharedListAttributedRow(
                        iconName: "paperclip",
                        title: L10n.Settings.Preferences.attachments,
                        actionIconType: .app
                    ) {}
                #endif
            }

            Section(
                header: Text(L10n.Settings.About.header),
                footer: SettingsFooterView()
            ) {
                SharedListAttributedRow(
                    iconName: "ellipsis.curlybraces",
                    title: L10n.Settings.About.opensource,
                    actionIconType: .outside
                ) {
                    openURL(AppVersion.openSourceUrlString)
                }

                SharedListAttributedRow(
                    iconName: "star",
                    title: L10n.Settings.About.rate,
                    actionIconType: .outside
                ) {
                    openURL(AppVersion.appstoreReviewUrlString)
                }
            }
        }
    }

    private var diagnosticsSection: some View {
        Section("Diagnostics") {
            SharedListAttributedRow(
                iconName: "doc.text.magnifyingglass",
                title: "Log Actions",
                actionIconType: .app
            ) {
                router.showScreen(.push) { _ in
                    LogActionsScreen()
                        .environmentObject(env)
                }
            }
        }
    }

    private func avatarIcon(_ account: BareJID) -> SharedListRowIconType {
        guard
            let data = viewModel.avatar?.data,
            let image = UIImage(data: data)
        else {
            return .charCircle(account.rawValue.firstLetter)
        }
        return .image(Image(uiImage: image), .clear)
    }

    private func importAvatar(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }
        do {
            guard
                let data = try await item.loadTransferable(type: Data.self),
                let image = UIImage(data: data),
                let pngData = image.pngData()
            else {
                throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
            }

            await viewModel.setAvatar(
                data: pngData,
                mimeType: "image/png",
                width: UInt32(image.size.width.rounded()),
                height: UInt32(image.size.height.rounded())
            )
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func openURL(_ value: String) {
        Task {
            guard let url = URL(string: value) else { return }
            await UIApplication.shared.open(url)
        }
    }

    private struct SettingsFooterView: View {
        var body: some View {
            HStack {
                Spacer()
                Text(AppVersion.version)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
                    .padding(UIConstants.Padding.default)
                Spacer()
            }
        }
    }
}

private extension XMPPConnectionState {
    var label: String {
        switch self {
        case .stopped:
            return "Stopped"
        case .connecting:
            return "Connecting"
        case .authenticating:
            return "Authenticating"
        case .sessionReady:
            return "Session ready"
        case .synchronizing:
            return "Synchronizing"
        case .ready:
            return "Online"
        case .suspended:
            return "Suspended"
        case .reconnecting(let attempt, let retryInMilliseconds):
            return "Reconnect #\(attempt) in \(retryInMilliseconds) ms"
        case .failed(let error):
            return error.description
        }
    }

    var tint: Color {
        switch self {
        case .ready:
            return .green
        case .failed:
            return .red
        case .stopped, .suspended:
            return .gray
        default:
            return .orange
        }
    }
}
