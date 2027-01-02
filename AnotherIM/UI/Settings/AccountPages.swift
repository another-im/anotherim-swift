import SwiftfulRouting
import SwiftUI
import UIKit

/// The account's sessions (XEP-0494; web's views/own-sessions.ts): online now and signed in but not connected, each
/// its device's glyph, its software and device, its state, and its system, address and since when; this device
/// first and marked. Another's access is ended by a swipe or the row's menu after a question. Without XEP-0494, the
/// devices online now and a line saying so.
struct SessionsScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: SessionsModel
    @State private var revoking: OwnSession?

    init(appEnv: AppEnvironment, account: BareJID) {
        _model = StateObject(wrappedValue: SessionsModel(appEnv: appEnv, account: account))
    }

    var body: some View {
        KitForm {
            switch model.phase {
            case .offline:
                Section {
                    SettingsQuietRow(text: String(localized: "Sessions.offline", defaultValue: "Connect to see your sessions"))
                }

            case .loading:
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }

            case .loaded(let list):
                sections(list)
            }
        }
        .settingsPage(String(localized: "Sessions.title", defaultValue: "Sessions"))
        .task(id: env.accountsRevision) { await model.load() }
        .task { await model.reloadWhenReady() }
        .refreshable { await model.load() }
        .alert(
            String(localized: "Sessions.revoke.title", defaultValue: "End this session?"),
            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
            presenting: revoking
        ) { session in
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Sessions.revoke", defaultValue: "Revoke"), role: .destructive) {
                Task { await model.revoke(session) }
            }
        } message: { session in
            Text(String(localized: "Sessions.revoke.message", defaultValue: "\(session.name) will have to sign in again"))
        }
        .alert(
            .globalError,
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func sections(_ list: OwnSessionList) -> some View {
        if !list.online.isEmpty {
            KitSection(
                title: String(localized: "Sessions.online", defaultValue: "Online now"),
                note: list.managed ? nil : String(localized: "Sessions.unmanaged", defaultValue: "Not offered by this server: these are your devices online now")
            ) {
                ForEach(list.online) { row($0) }
            }
        }
        if !list.signedIn.isEmpty {
            KitSection(title: String(localized: "Sessions.signedIn", defaultValue: "Signed in, not connected")) {
                ForEach(list.signedIn) { row($0) }
            }
        }
        if list.online.isEmpty, list.signedIn.isEmpty, !list.managed {
            Section {
                SettingsQuietRow(text: String(localized: "Sessions.unsupported", defaultValue: "Not offered by this server"))
            }
        }
    }

    private func row(_ session: OwnSession) -> some View {
        let details = Self.details(session)
        return HStack(alignment: .center, spacing: SharedStyle.Space.x12) {
            KitIconTile(systemImage: Self.glyph(session.form), tint: session.here ? Color(.systemGreen) : Color(.systemGray))
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                (Text(session.name).foregroundStyle(SharedStyle.Colors.Text.main)
                    + Text(session.device.isEmpty ? "" : " · \(session.device)").foregroundStyle(SharedStyle.Colors.Text.sub))
                    .font(SharedStyle.Fonts.body)
                Text(Self.status(session, now: .now))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if !details.isEmpty {
                    Text(details)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if session.here {
                Text(String(localized: "Sessions.thisDevice", defaultValue: "this device"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
        .accessibilityElement(children: .combine)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if session.canRevoke {
                Button(String(localized: "Sessions.revoke", defaultValue: "Revoke"), role: .destructive) {
                    revoking = session
                }
            }
        }
        .kitHoldMenu {
            guard session.canRevoke else { return [] }
            return [.item(KitMenuItem(id: "revoke", title: String(localized: "Sessions.revoke", defaultValue: "Revoke"), systemImage: "xmark.circle", role: .destructive) {
                revoking = session
            })]
        }
    }
}

extension SessionsScreen {
    static func glyph(_ form: String) -> String {
        switch form {
        case "phone", "handheld": "iphone"
        case "tablet": "ipad"
        case "web": "globe"
        case "pc": "desktopcomputer"
        default: "app.connected.to.app.below.fill"
        }
    }

    /// the form in words, for a session whose system is not known
    static func formWord(_ form: String) -> String {
        switch form {
        case "phone", "handheld": String(localized: "Sessions.form.phone", defaultValue: "Phone")
        case "tablet": String(localized: "Sessions.form.tablet", defaultValue: "Tablet")
        case "web": String(localized: "Sessions.form.web", defaultValue: "Browser")
        case "pc": String(localized: "Sessions.form.pc", defaultValue: "Computer")
        default: ""
        }
    }

    /// online, waiting to resume, or when it was last seen
    static func status(_ session: OwnSession, now: Date) -> String {
        if session.connected {
            return String(localized: "Sessions.status.online", defaultValue: "Online")
        }
        if session.hibernated {
            return String(localized: "Sessions.status.waiting", defaultValue: "Waiting to reconnect")
        }
        guard let seen = session.lastSeen else {
            return String(localized: "Sessions.status.notConnected", defaultValue: "Not connected")
        }
        let date = now.timeIntervalSince(seen) < 86400
            ? seen.formatted(.relative(presentation: .named))
            : seen.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Sessions.status.lastSeen", defaultValue: "Last seen \(date)")
    }

    /// the system or form, the address, since when, and push
    static func details(_ session: OwnSession) -> String {
        let platform = session.platform.isEmpty ? formWord(session.form) : session.platform
        var when = ""
        if session.connected, let since = session.since {
            let date = since.formatted(date: .abbreviated, time: .shortened)
            when = String(localized: "Sessions.connectedSince", defaultValue: "Connected since \(date)")
        } else if let first = session.firstSeen {
            let date = first.formatted(date: .abbreviated, time: .shortened)
            when = String(localized: "Sessions.signedInOn", defaultValue: "Signed in \(date)")
        }
        let pushName = String(localized: "Sessions.push", defaultValue: "Push notifications")
        let push = session.push && session.name != pushName ? pushName : ""
        return [platform, session.ip, when, push].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// What an account's server is and offers: its domain, software, endpoint and push; its identities; and every feature
/// it lists, the known ones with their XEP and name.
struct ServerCapabilitiesScreen: View {
    @StateObject private var viewModel: ServerCapabilitiesViewModel

    init(appEnv: AppEnvironment, account: BareJID) {
        _viewModel = StateObject(wrappedValue: ServerCapabilitiesViewModel(appEnv: appEnv, account: account))
    }

    var body: some View {
        KitForm {
            KitSection(title: String(localized: "Settings.Account.capabilities.server")) {
                KitValueRow(title: String(localized: "Settings.Account.capabilities.domain"), value: viewModel.account.domain)
                if let software = viewModel.software {
                    if !software.name.isEmpty {
                        KitValueRow(title: String(localized: "Settings.Account.capabilities.software"), value: software.name)
                    }
                    if !software.version.isEmpty {
                        KitValueRow(title: String(localized: "Settings.Account.capabilities.version"), value: software.version)
                    }
                    if !software.os.isEmpty {
                        KitValueRow(title: String(localized: "Settings.Account.capabilities.os"), value: software.os)
                    }
                }
                if !viewModel.endpoint.isEmpty {
                    KitValueRow(title: String(localized: "Settings.Account.capabilities.endpoint"), value: viewModel.endpoint)
                }
                KitValueRow(title: String(localized: "Settings.Account.capabilities.push", defaultValue: "Push notifications"), value: viewModel.pushLabel)
            }
            if !viewModel.identities.isEmpty {
                KitSection(title: String(localized: "Settings.Account.capabilities.identities")) {
                    ForEach(Array(viewModel.identities.enumerated()), id: \.offset) { _, identity in
                        VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                            Text(identity.name.isEmpty ? "\(identity.category) / \(identity.type)" : identity.name)
                                .font(SharedStyle.Fonts.body)
                            Text(verbatim: "\(identity.category) / \(identity.type)")
                                .font(SharedStyle.Fonts.caption.monospaced())
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                }
            }
            KitSection(title: String(localized: .settingsAccountCapabilitiesHeader)) {
                features
            }
        }
        .settingsPage(String(localized: .settingsAccountCapabilitiesHeader))
        .task { await viewModel.activate() }
        .onDisappear { viewModel.stop() }
    }

    @ViewBuilder
    private var features: some View {
        if viewModel.isLoading, viewModel.features.isEmpty {
            SettingsQuietRow(text: String(localized: .settingsAccountCapabilitiesLoading), isWorking: true)
        } else if let error = viewModel.errorMessage, viewModel.features.isEmpty {
            SettingsQuietRow(text: error)
        } else if viewModel.features.isEmpty {
            SettingsQuietRow(text: viewModel.isOnline
                ? String(localized: .settingsAccountCapabilitiesEmpty)
                : String(localized: .settingsAccountCapabilitiesUnavailable))
        } else {
            ForEach(viewModel.features, id: \.self) { feature in
                let descriptor = ServerCapabilityCatalog.descriptor(for: feature)
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x12) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(SharedStyle.Colors.Status.green)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                        if let descriptor {
                            Text(verbatim: "\(descriptor.xep) · \(descriptor.title)")
                                .font(SharedStyle.Fonts.body)
                        }
                        Text(feature)
                            .font(SharedStyle.Fonts.caption.monospaced())
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }
}

/// Back up the whole install (web's views/backup-sheet.ts): the format, the passphrase twice or, for the portable
/// document, whether passwords go in; then what was written and Share. Cancel and Back up in the bar, Done after.
struct BackupExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: BackupExportModel
    @State private var sharing: BackupShareItem?

    init(appEnv: AppEnvironment) {
        _model = StateObject(wrappedValue: {
            // no other sheet is up: whatever is staged was left behind
            BackupExportModel.sweepStaged()
            return BackupExportModel(api: try? appEnv.api())
        }())
    }

    var body: some View {
        KitFormSheet(
            title: model.result == nil
                ? String(localized: "Backup.title", defaultValue: "Back up")
                : String(localized: "Backup.done.title", defaultValue: "Backed up"),
            confirmTitle: model.result == nil
                ? String(localized: "Backup.action", defaultValue: "Back up")
                : String(localized: "Backup.done", defaultValue: "Done"),
            canConfirm: model.result != nil || model.canBackUp,
            isWorking: model.busy,
            error: model.busy ? nil : model.error,
            onCancel: model.result == nil ? { dismiss() } : nil,
            onConfirm: {
                if model.result == nil {
                    Task { await backUp() }
                } else {
                    dismiss()
                }
            },
            content: {
                if let result = model.result, let file = model.file {
                    summary(result, file: file)
                } else {
                    form
                }
            }
        )
        .disabled(model.busy)
        .interactiveDismissDisabled(model.busy)
        .sheet(item: $sharing) { item in
            KitActivitySheet(items: [item.url])
        }
        .onDisappear { model.discard() }
    }

    private func backUp() async {
        if await model.backUp(), let file = model.file {
            sharing = BackupShareItem(url: file)
        }
    }

    @ViewBuilder
    private var form: some View {
        KitSection(title: String(localized: "Backup.format", defaultValue: "Format"), note: model.isPlain ? Self.plainCaption : Self.sealedCaption) {
            Picker(selection: $model.format) {
                Text(String(localized: "Backup.format.sealed", defaultValue: "Encrypted backup (.aimbak)"))
                    .tag(TackyTypes.BackupFormat.sealed)
                Text(String(localized: "Backup.format.plain", defaultValue: "Portable document (.xml), for other XMPP software"))
                    .tag(TackyTypes.BackupFormat.plain)
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(model.busy)
        }
        if model.isPlain {
            Section {
                KitToggleRow(title: String(localized: "Backup.passwords", defaultValue: "Include account passwords"), isOn: $model.passwords)
                    .disabled(model.busy)
            }
        } else {
            Section {
                SecureField(String(localized: "Backup.passphrase", defaultValue: "Passphrase"), text: $model.passphrase)
                    .textContentType(.newPassword)
                SecureField(String(localized: "Backup.passphrase.repeat", defaultValue: "Repeat the passphrase"), text: $model.confirmation)
                    .textContentType(.newPassword)
            } footer: {
                if model.mismatch {
                    KitSectionNote(text: String(localized: "Backup.passphrase.mismatch", defaultValue: "They don’t match yet"), isProblem: true)
                }
            }
            .font(SharedStyle.Fonts.body)
            .disabled(model.busy)
        }
        if model.busy {
            Section {
                SettingsQuietRow(text: String(localized: "Backup.writing", defaultValue: "Writing \(model.fileName)…"), isWorking: true)
            }
        }
    }

    @ViewBuilder
    private func summary(_ result: TackyTypes.BackupSummary, file: URL) -> some View {
        KitSection(note: String(localized: "Backup.done.footer", defaultValue: "Share it now: it’s removed from here when this sheet closes")) {
            KitRow(
                title: file.lastPathComponent,
                subtitle: ByteCountFormatter.string(fromByteCount: Int64(result.bytes), countStyle: .file),
                leading: { SettingsIcon.backup.tile },
                trailing: { EmptyView() }
            )
        }
        KitSection(title: String(localized: "Backup.done.accounts", defaultValue: "Accounts")) {
            if result.accounts.isEmpty {
                SettingsQuietRow(text: String(localized: "Backup.done.noAccounts", defaultValue: "No accounts in it"))
            } else {
                ForEach(result.accounts, id: \.self) { account in
                    Text(account)
                        .font(SharedStyle.Fonts.body)
                }
            }
        }
        Section {
            KitActionRow(title: String(localized: "Backup.share", defaultValue: "Share…"), systemImage: "square.and.arrow.up") {
                sharing = BackupShareItem(url: file)
            }
        }
    }

    static let sealedCaption = String(localized: "Backup.sealed.caption", defaultValue: "Opens only with this passphrase. Lose it and the backup is gone")

    static let plainCaption = String(
        localized: "Backup.plain.caption",
        defaultValue: "XEP-0227. Not encrypted: anyone with the file can read it, passwords included"
    )
}

private struct BackupShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// The debugging tools: each account's server, the logs (collect, and while on share and delete), the push tokens, and
/// in a debug build the push diagnostics.
struct DebugSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let accounts: [AccountRecord]

    @State private var collectsLogs = false
    @State private var showsDeleteLogsAlert = false
    @State private var sharePayload: BackupShareItem?
    @State private var isExportingLogs = false
    @State private var isDeletingLogs = false
    #if DEBUG
        @State private var pushDiagnostics: AppPushDiagnosticsSnapshot?
    #endif

    var body: some View {
        KitForm {
            KitSection(title: String(localized: .settingsAccountCapabilitiesHeader)) {
                ForEach(accounts, id: \.bareJID) { account in
                    SettingsLinkRow(icon: .server, title: account.bareJID.rawValue) {
                        router.showScreen(.push) { _ in
                            ServerCapabilitiesScreen(appEnv: env, account: account.bareJID)
                        }
                    }
                }
            }
            logsSection
            pushSection
            #if DEBUG
                pushDiagnosticsSection
            #endif
        }
        .settingsPage(SettingsPage.debug.title)
        .onAppear { collectsLogs = env.logStore.isOn }
        #if DEBUG
            .task { await refreshPushDiagnostics() }
        #endif
            .alert(String(localized: .settingsDiagnosticsDeleteLogs), isPresented: $showsDeleteLogsAlert) {
                Button(.globalCancel, role: .cancel) {}
                Button(.settingsDiagnosticsDeleteLogs, role: .destructive) {
                    Task { await deleteLogs() }
                }
            } message: {
                Text(.settingsDiagnosticsDeleteConfirmation)
            }
            .sheet(item: $sharePayload) { payload in
                KitActivitySheet(items: [payload.url])
            }
    }

    private var logsSection: some View {
        KitSection(title: String(localized: .settingsDiagnosticsHeader)) {
            SettingsToggleRow(
                icon: .collectLogs,
                title: String(localized: "Settings.Diagnostics.collect", defaultValue: "Collect logs"),
                subtitle: String(localized: "Settings.Diagnostics.collect.note", defaultValue: "The log holds the addresses of the people you talk to"),
                isOn: Binding(get: { collectsLogs }, set: { on in Task { await collectLogs(on) } })
            )
            if collectsLogs {
                SettingsActionRow(icon: .logs, title: String(localized: .settingsDiagnosticsShareLogs)) {
                    Task { await shareLogs() }
                }
                .disabled(isDeletingLogs || isExportingLogs)
                SettingsActionRow(icon: .deleteLogs, title: String(localized: .settingsDiagnosticsDeleteLogs), isDestructive: true) {
                    showsDeleteLogsAlert = true
                }
                .disabled(isDeletingLogs)
            }
        }
    }

    private var pushSection: some View {
        KitSection(title: String(localized: "Settings.push.header", defaultValue: "Push notifications")) {
            tokenRow(String(localized: "Settings.push.token", defaultValue: "Notification token"), env.regularPushTokenHex)
            tokenRow(String(localized: "Settings.push.callToken", defaultValue: "Call token"), env.voIPPushTokenHex)
            KitValueRow(
                title: String(localized: "Settings.push.environment", defaultValue: "APNs environment"),
                value: AppPushConfiguration.isSandbox
                    ? String(localized: "Settings.push.environment.sandbox", defaultValue: "Sandbox")
                    : String(localized: "Settings.push.environment.production", defaultValue: "Production")
            )
            KitValueRow(title: String(localized: "Settings.push.service", defaultValue: "Push service"), value: AppPushConfiguration.serviceJID)
        }
    }

    @ViewBuilder
    private func tokenRow(_ title: String, _ token: String?) -> some View {
        if let token {
            KitFactRow(caption: title, value: token, isMonospaced: true, onCopy: { copy(token) }, trailing: {
                KitBarButton(systemImage: "document.on.document", label: String(localized: .chatMessageActionsCopy)) { copy(token) }
            })
        } else {
            KitValueRow(title: title, value: String(localized: "Settings.push.noToken", defaultValue: "Not received yet"))
        }
    }

    private func copy(_ token: String) {
        UIPasteboard.general.string = token
        router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: .chatCardCopied)))
    }

    private func collectLogs(_ on: Bool) async {
        collectsLogs = on
        do {
            try await env.logStore.setOn(on)
        } catch {
            router.showStatusToast(.warning(title: XMPPError.from(error).message))
        }
        collectsLogs = env.logStore.isOn
    }

    #if DEBUG
        private var pushDiagnosticsSection: some View {
            KitSection(title: "Push diagnostics") {
                if let pushDiagnostics {
                    ForEach(Self.rows(pushDiagnostics), id: \.0) { title, value in
                        VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                            Text(verbatim: title)
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                            Text(verbatim: value)
                                .font(SharedStyle.Fonts.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                } else {
                    ProgressView()
                }
                KitActionRow(title: "Refresh", systemImage: "arrow.clockwise") {
                    Task { await refreshPushDiagnostics() }
                }
            }
        }

        private static func rows(_ snapshot: AppPushDiagnosticsSnapshot) -> [(String, String)] {
            [
                ("Notification authorization", snapshot.authorization),
                ("Alerts / sounds", "\(snapshot.alerts) / \(snapshot.sounds)"),
                ("Push module (APNs token)", snapshot.pushModule),
                ("Push module (PushKit token)", snapshot.voipPushModule),
                ("Regular call-push", snapshot.regularCallPush),
                ("VoIP call-push", snapshot.voIPCallPush),
                ("Encryption key SHA-256", snapshot.publicKeyFingerprint),
                ("Last regular enable", snapshot.regularRegistration),
                ("Last VoIP enable", snapshot.voIPRegistration),
                ("Last NSE push", snapshot.regularPush),
                ("Last NSE decrypt", snapshot.regularDecrypt),
                ("Last VoIP push", snapshot.voIPPush),
                ("Last VoIP decrypt", snapshot.voIPDecrypt),
                ("Last CallKit report", snapshot.voIPCallKit),
                ("Last JMI", snapshot.voIPJMI)
            ]
        }

        private func refreshPushDiagnostics() async {
            pushDiagnostics = await env.pushDiagnosticsSnapshot()
        }
    #endif

    private func shareLogs() async {
        guard !isExportingLogs else { return }
        isExportingLogs = true
        defer { isExportingLogs = false }
        do {
            guard let url = try await env.logStore.export() else {
                router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsNoLogs)))
                return
            }
            sharePayload = BackupShareItem(url: url)
        } catch {
            router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsExportFailed)))
        }
    }

    private func deleteLogs() async {
        guard !isDeletingLogs else { return }
        isDeletingLogs = true
        defer { isDeletingLogs = false }
        do {
            try await env.logStore.clear()
            router.showStatusToast(.normal(iconName: "trash", title: String(localized: .settingsDiagnosticsDeleteSuccess)))
        } catch {
            router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsDeleteFailed)))
        }
    }
}
