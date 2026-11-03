import AnotherComponents
import AnotherDesign
import AnotherModels
import SettingsCore
import SwiftUI

/// The accounts on the settings root, first of all as "you" is in Signal
/// and Telegram: a card each, its picture, name, address and connection,
/// opening its profile; Add Account under them.
struct AccountsSection: View {
    let model: AccountsListModel
    let client: AccountsClient
    let onAdd: (() -> Void)?
    let security: ((String) -> AnyView)?

    var body: some View {
        Section {
            ForEach(model.accounts) { account in
                NavigationLink {
                    AccountView(model: AccountModel(jid: account.jid, client: client), client: client, security: security)
                } label: {
                    HStack(spacing: Space.medium) {
                        AvatarView(
                            Avatar(name: account.name, jid: account.jid, image: client.avatar(account.jid).flatMap(Image.init(data:))),
                            size: AvatarSize.header
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: account.name).font(.title3.weight(.semibold)).lineLimit(1)
                            Text(verbatim: account.jid).font(.listPreview).foregroundStyle(.secondary).lineLimit(1)
                            ConnectionLabel(connection: account.connection)
                        }
                    }
                    .padding(.vertical, Space.tight)
                }
                .accessibilityIdentifier("settings.account.\(account.jid)")
            }
            if let onAdd {
                // In the text's colour: the dark theme's pale accent reads as disabled.
                Button(action: onAdd) { row("Add Account", "person.badge.plus") }
                    .tint(.primary)
                    .accessibilityIdentifier("settings.addAccount")
            }
        }
        .task { await model.watch() }
    }
}

/// An account's connection in a word after a coloured dot (the status
/// colours are for symbols: as text they fail contrast on white).
struct ConnectionLabel: View {
    let connection: Account.Connection

    var body: some View {
        HStack(spacing: Space.tight) {
            Image(systemName: "circle.fill").font(.caption2).imageScale(.small).foregroundStyle(color).accessibilityHidden(true)
            text.font(.listMeta).foregroundStyle(.secondary)
        }
    }

    private var text: Text {
        switch connection {
        case .disabled: Text("Disabled", bundle: .module)
        case .offline: Text("Offline", bundle: .module)
        case .connecting: Text("Connecting", bundle: .module)
        case .synchronizing: Text("Synchronizing", bundle: .module)
        case .online: Text("Online", bundle: .module)
        case .reconnecting: Text("Reconnecting", bundle: .module)
        case .failed: Text("Connection failed", bundle: .module)
        }
    }

    private var color: Color {
        switch connection {
        case .online: .positive
        case .failed: .negative
        case .disabled, .offline: .secondary
        case .connecting, .synchronizing, .reconnecting: .warning
        }
    }
}

/// An account's keys and certificates, the security feature's page. The
/// same for the same account: a destination made anew with each redraw
/// (a closure's view) kept the navigation updating it without end.
private struct SecurityPage: View, Equatable {
    let jid: String
    let make: (String) -> AnyView

    var body: some View { make(jid) }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.jid == rhs.jid }
}

/// One account's profile: its picture, name, address and status, then the
/// account itself (connection, server, passwords, removal), its keys and
/// certificates, and the people it blocks, each a page of its own.
public extension EnvironmentValues {
    /// Opens an account's own chat (Saved messages), by the account's address;
    /// nil where the settings cannot reach the chats (the Mac's Settings window).
    @Entry var openSavedMessages: ((String) -> Void)?
}

struct AccountView: View {
    @State private var model: AccountModel
    @Environment(\.openSavedMessages) private var openSavedMessages
    let client: AccountsClient
    let security: ((String) -> AnyView)?
    @Environment(\.dismiss) private var dismiss
    /// The account page is open (on top, or under a page of its own): its
    /// alert, not this one, says what went wrong, so only one asks.
    @State private var showsAccount = false

    init(model: AccountModel, client: AccountsClient, security: ((String) -> AnyView)?) {
        _model = State(initialValue: model)
        (self.client, self.security) = (client, security)
    }

    var body: some View {
        Form {
            if let details = model.details {
                profile(details)
                status
                if let openSavedMessages {
                    Section {
                        Button { openSavedMessages(model.jid) } label: { row("Saved messages", "bookmark") }
                            .tint(.primary)
                            .accessibilityIdentifier("settings.account.saved")
                    }
                }
                Section {
                    NavigationLink {
                        AccountSettingsView(model: model, client: client).onAppear { showsAccount = true }
                    } label: {
                        LabeledContent {
                            ConnectionLabel(connection: details.account.connection)
                        } label: {
                            row("Account", "at")
                        }
                    }
                    .accessibilityIdentifier("settings.account.connection")
                    if let security {
                        NavigationLink { SecurityPage(jid: model.jid, make: security).equatable() } label: { row("Keys and Certificates", "lock.shield") }
                            .accessibilityIdentifier("settings.account.security")
                    }
                    NavigationLink { ProfileEditor(jid: model.jid, client: client) } label: {
                        row("Profile", "person.text.rectangle")
                    }
                    .accessibilityIdentifier("settings.account.profile")
                    NavigationLink { GatewaysView(jid: model.jid, client: client) } label: {
                        row("Other Networks", "point.3.connected.trianglepath.dotted")
                    }
                    .accessibilityIdentifier("settings.account.gateways")
                    NavigationLink { SessionsView(jid: model.jid, client: client) } label: {
                        row("Sessions", "laptopcomputer.and.iphone")
                    }
                    .accessibilityIdentifier("settings.account.sessions")
                    NavigationLink { LinkDeviceView(jid: model.jid, client: client) } label: {
                        row("Link a Device", "qrcode")
                    }
                    .accessibilityIdentifier("settings.account.linkDevice")
                    NavigationLink { BlockedView(model: BlockedModel(jid: model.jid, client: client)) } label: {
                        row("Blocked Contacts", "hand.raised.slash")
                    }
                    .accessibilityIdentifier("settings.account.blocked")
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if model.details == nil { ProgressView() }
        }
        .navigationTitle(Text(verbatim: model.details?.account.name ?? model.jid))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // Back from any page over it; a page over the account page keeps it set.
        .onAppear { showsAccount = false }
        .disabled(model.isWorking)
        .toolbar {
            if model.isWorking {
                ToolbarItem(placement: .primaryAction) { ProgressView().controlSize(.small) }
            }
        }
        .task { await model.watch() }
        .onChange(of: model.isGone) { _, gone in if gone { dismiss() } }
        .notChangedAlert(model, when: !showsAccount)
    }

    @ViewBuilder
    private func profile(_ details: AccountDetails) -> some View {
        // A section of its own: sharing one with the name, the clear header
        // took the name row's top corners.
        Section {
            VStack(spacing: Space.small) {
                EditableAvatar(
                    Avatar(name: details.account.name, jid: model.jid, image: model.avatar.flatMap(Image.init(data:))),
                    size: AvatarSize.profile,
                    onPick: { data in Task { await model.publishAvatar(data) } },
                    onRemove: model.avatar == nil ? nil : { Task { await model.clearAvatar() } }
                )
                .disabled(!details.isOnline)
                Text(verbatim: details.account.name).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                Text(verbatim: model.jid).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        Section {
            LabeledContent {
                TextField(text: $model.nicknameDraft, prompt: Text(verbatim: details.account.name)) {
                    Text("Name", bundle: .module)
                }
                .multilineTextAlignment(.trailing)
                .onSubmit { Task { await model.saveNickname() } }
                .disabled(!details.isOnline)
                .accessibilityIdentifier("settings.account.name")
            } label: {
                Text("Name", bundle: .module)
            }
            if model.isNicknameChanged {
                Button { Task { await model.saveNickname() } } label: { Text("Save Name", bundle: .module) }
            }
        } footer: {
            if !details.isOnline {
                Text("Enable this account and wait for it to connect before editing the profile.", bundle: .module)
            }
        }
    }

    private var status: some View {
        Section {
            TextField(text: $model.statusDraft, prompt: Text("Status", bundle: .module), axis: .vertical) {
                Text("Status", bundle: .module)
            }
            .accessibilityIdentifier("settings.account.status")
            if model.isStatusChanged {
                Button { Task { await model.saveStatus() } } label: { Text("Save Status", bundle: .module) }
            }
        } header: {
            Text("Current Status", bundle: .module)
        } footer: {
            Text("One status for all your devices: your contacts see it wherever you are online. It may begin with an emoji.", bundle: .module)
        }
    }
}

private extension View {
    /// What the account model could not do, while this page is the one on top.
    func notChangedAlert(_ model: AccountModel, when visible: Bool = true) -> some View {
        alert(Text("Not changed", bundle: .module), isPresented: Binding(
            get: { visible && model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }
}

/// The account behind the profile: whether it is on and how it connects,
/// its passwords and server, and at the bottom the ways to remove it.
private struct AccountSettingsView: View {
    @Bindable var model: AccountModel
    let client: AccountsClient
    @State private var confirming: Confirmation?

    private enum Confirmation: Identifiable {
        case clearHistory, remove, delete
        var id: Self { self }
    }

    var body: some View {
        Form {
            if let details = model.details {
                connection(details)
                Section {
                    NavigationLink { ServerView(jid: model.jid, client: client) } label: {
                        row("Server", "server.rack")
                    }
                    .accessibilityIdentifier("settings.account.server")
                }
                actions(details)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Account", bundle: .module))
        .disabled(model.isWorking)
        .toolbar {
            if model.isWorking {
                ToolbarItem(placement: .primaryAction) { ProgressView().controlSize(.small) }
            }
        }
        .notChangedAlert(model)
        .alert(Text("You will be logged out", bundle: .module), isPresented: $model.pendingDisable) {
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button(role: .destructive) { Task { await model.confirmDisable() } } label: { Text("Disable Account", bundle: .module) }
        } message: {
            Text("Disabling the last active account will return you to the welcome screen.", bundle: .module)
        }
    }

    private func connection(_ details: AccountDetails) -> some View {
        Section {
            Toggle(isOn: Binding(get: { details.enabled }, set: { on in Task { await model.setEnabled(on) } })) {
                Text("Enabled", bundle: .module)
            }
            .accessibilityIdentifier("settings.account.enabled")
            LabeledContent {
                ConnectionLabel(connection: details.account.connection)
            } label: {
                Text("Connection", bundle: .module)
            }
            NavigationLink {
                EndpointForm(model: model, saved: details.websocketURL)
            } label: {
                LabeledContent {
                    if details.websocketURL.isEmpty { Text("TCP", bundle: .module) } else { Text(verbatim: details.websocketURL) }
                } label: {
                    Text("WebSocket URL", bundle: .module)
                }
            }
            .accessibilityIdentifier("settings.account.websocket")
            NavigationLink { PasswordForm(model: model, atServer: true) } label: { Text("Change Password", bundle: .module) }
                .disabled(!details.isOnline)
                .accessibilityIdentifier("settings.account.changePassword")
            NavigationLink { PasswordForm(model: model, atServer: false) } label: { Text("Stored Password", bundle: .module) }
                .accessibilityIdentifier("settings.account.storedPassword")
        }
    }

    @ViewBuilder
    private func actions(_ details: AccountDetails) -> some View {
        Section {
            confirmed(.clearHistory) { Text("Clear Local Message History", bundle: .module) }
            confirmed(.remove) { Text("Remove Account from This Device", bundle: .module) }
        } footer: {
            Text("Both leave the account on its server: it can be signed in to again.", bundle: .module)
        }
        Section {
            confirmed(.delete) { Text("Delete Account from Server", bundle: .module) }
                .disabled(!details.isOnline)
        } footer: {
            Text("Deletes the account itself, at the server, for good: its address, contacts and archive. Needs the account online.", bundle: .module)
        }
    }

    // MARK: Confirmations

    /// A destructive button that asks first, its dialog anchored to it.
    private func confirmed(_ which: Confirmation, label: () -> Text) -> some View {
        Button(role: .destructive) { confirming = which } label: { label() }
            .confirmationDialog(confirmationTitle, isPresented: Binding(
                get: { confirming == which },
                set: { if !$0 { confirming = nil } }
            ), titleVisibility: .visible) {
                Button(role: .destructive) {
                    Task {
                        switch which {
                        case .clearHistory: await model.clearHistory()
                        case .remove: await model.remove()
                        case .delete: await model.deleteFromServer()
                        }
                    }
                } label: {
                    confirmationAction(which)
                }
            } message: {
                confirmationMessage(which)
            }
    }

    private var confirmationTitle: Text {
        switch confirming {
        case .clearHistory: Text("Clear local message history?", bundle: .module)
        case .remove: Text("Remove account from this device?", bundle: .module)
        case .delete: Text("Delete account from server?", bundle: .module)
        case nil: Text(verbatim: "")
        }
    }

    private func confirmationAction(_ which: Confirmation) -> Text {
        switch which {
        case .clearHistory: Text("Clear History", bundle: .module)
        case .remove: Text("Remove", bundle: .module)
        case .delete: Text("Delete", bundle: .module)
        }
    }

    private func confirmationMessage(_ which: Confirmation) -> Text {
        switch which {
        case .clearHistory:
            Text("Messages stored on this device will be deleted. The server archive is not deleted.", bundle: .module)

        case .remove:
            Text("This deletes its local cache: the message history, the files and the encryption keys on this device. The account stays on the server.", bundle: .module)

        case .delete:
            Text("This requests permanent account deletion from the XMPP server. Local account data will be removed only after the server confirms deletion.", bundle: .module)
        }
    }
}

/// The WebSocket URL, or TCP when empty.
private struct EndpointForm: View {
    let model: AccountModel
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(model: AccountModel, saved: String) {
        self.model = model
        _text = State(initialValue: saved)
    }

    var body: some View {
        let valid = AccountModel.isWebsocketURL(text.trimmingCharacters(in: .whitespaces))
        Form {
            Section {
                TextField(text: $text, prompt: Text(verbatim: "wss://example.com/xmpp-websocket")) {
                    Text("WebSocket URL", bundle: .module)
                }
                .autocorrectionDisabled()
                #if os(iOS)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .labeled(Text("WebSocket URL", bundle: .module))
            } footer: {
                if valid {
                    Text("Leave empty to connect over TCP. A change takes effect at the next connect.", bundle: .module)
                } else {
                    Text("Enter a ws:// or wss:// address", bundle: .module).foregroundStyle(.negative)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("WebSocket URL", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task {
                        if await model.setWebsocketURL(text) { dismiss() }
                    }
                } label: {
                    Text("Save", bundle: .module)
                }
                .disabled(!valid)
            }
        }
    }
}

/// A new password, typed twice: at the server and here, or only here.
private struct PasswordForm: View {
    let model: AccountModel
    let atServer: Bool
    @State private var password = ""
    @State private var repeated = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let mismatch = !repeated.isEmpty && password != repeated
        Form {
            Section {
                SecureField(text: $password) { Text("New Password", bundle: .module) }
                    .textContentType(.newPassword)
                SecureField(text: $repeated) { Text("Confirm New Password", bundle: .module) }
                    .textContentType(.newPassword)
            } footer: {
                if mismatch {
                    Text("Passwords do not match.", bundle: .module).foregroundStyle(.negative)
                } else if atServer {
                    Text("Changed at the server (XEP-0077) and kept here.", bundle: .module)
                } else {
                    Text("Only the copy kept on this device changes; use it after the password was changed elsewhere.", bundle: .module)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(atServer ? Text("Change Password", bundle: .module) : Text("Stored Password", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task {
                        await model.setPassword(password, atServer: atServer)
                        if model.error == nil { dismiss() }
                    }
                } label: {
                    Text("Save", bundle: .module)
                }
                .disabled(password.isEmpty || password != repeated)
            }
        }
    }
}

/// The addresses the account blocks.
private struct BlockedView: View {
    @State var model: BlockedModel
    @State private var confirmingAll = false

    var body: some View {
        Form {
            if case .loaded(let jids) = model.state, !jids.isEmpty {
                Section {
                    ForEach(jids, id: \.self) { jid in
                        LabeledContent {
                            Button { Task { await model.unblock([jid]) } } label: { Text("Unblock", bundle: .module) }
                        } label: {
                            Text(verbatim: jid)
                        }
                        .swipeActions {
                            Button { Task { await model.unblock([jid]) } } label: { Text("Unblock", bundle: .module) }
                        }
                    }
                }
                Section {
                    Button(role: .destructive) { confirmingAll = true } label: { Text("Unblock All", bundle: .module) }
                        .confirmationDialog(Text("Unblock everyone on this list?", bundle: .module), isPresented: $confirmingAll, titleVisibility: .visible) {
                            Button(role: .destructive) { Task { await model.unblock(nil) } } label: { Text("Unblock All", bundle: .module) }
                        }
                }
            }
        }
        .formStyle(.grouped)
        .overlay { placeholder }
        .navigationTitle(Text("Blocked Contacts", bundle: .module))
        .task { await model.load() }
        .refreshable { await model.load() }
        .alert(Text("Not changed", bundle: .module), isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        switch model.state {
        case .loading:
            ProgressView()

        case .unsupported:
            ContentUnavailableView {
                Label { Text("Blocking Not Supported", bundle: .module) } icon: { Image(systemName: "hand.raised.slash") }
            } description: {
                Text("The server does not support XMPP blocking.", bundle: .module)
            }

        case .loaded(let jids) where jids.isEmpty:
            ContentUnavailableView {
                Label { Text("No Blocked Contacts", bundle: .module) } icon: { Image(systemName: "hand.raised.slash") }
            } description: {
                Text("People you block cannot message or call you.", bundle: .module)
            }

        case .loaded:
            EmptyView()
        }
    }
}

/// What the account's server says of itself.
private struct ServerView: View {
    let jid: String
    let client: AccountsClient
    @State private var info: ServerInfo?
    @State private var error: String?

    var body: some View {
        Form {
            if let info {
                Section {
                    LabeledContent { Text(verbatim: info.domain) } label: { Text("Domain", bundle: .module) }
                    if !info.software.isEmpty { LabeledContent { Text(verbatim: info.software) } label: { Text("Software", bundle: .module) } }
                    if !info.version.isEmpty { LabeledContent { Text(verbatim: info.version) } label: { Text("Version", bundle: .module) } }
                    if !info.os.isEmpty { LabeledContent { Text(verbatim: info.os) } label: { Text("Operating System", bundle: .module) } }
                    if !info.endpoint.isEmpty { LabeledContent { Text(verbatim: info.endpoint) } label: { Text("Connected Endpoint", bundle: .module) } }
                    LabeledContent { push(info.push) } label: { Text("Push Notifications", bundle: .module) }
                }
                if !info.identities.isEmpty {
                    Section {
                        ForEach(info.identities, id: \.self) { identity in
                            VStack(alignment: .leading) {
                                Text(verbatim: identity.name.isEmpty ? "\(identity.category) / \(identity.type)" : identity.name)
                                Text(verbatim: "\(identity.category) / \(identity.type)").font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("Server Identities", bundle: .module)
                    }
                }
                Section {
                    if info.features.isEmpty {
                        Text("The server reported no capabilities.", bundle: .module).foregroundStyle(.secondary)
                    }
                    ForEach(info.features, id: \.self) { feature in
                        VStack(alignment: .leading) {
                            if let xep = ServerInfo.xep(for: feature) {
                                Text(verbatim: "\(xep.number) · \(xep.title)")
                            }
                            Text(verbatim: feature).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("Server Capabilities", bundle: .module)
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if let error {
                ContentUnavailableView {
                    Label { Text("Server Not Reached", bundle: .module) } icon: { Image(systemName: "server.rack") }
                } description: {
                    Text(verbatim: error)
                } actions: {
                    Button { Task { await load() } } label: { Text("Try Again", bundle: .module) }
                }
            } else if info == nil {
                ProgressView()
            }
        }
        .navigationTitle(Text("Server", bundle: .module))
        .task { await load() }
    }

    private func load() async {
        error = nil
        do {
            info = try await client.server(jid)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func push(_ push: ServerInfo.Push) -> Text {
        switch push {
        case .supported: Text("Supported", bundle: .module)
        case .unsupported: Text("Not supported", bundle: .module)
        case .unknown: Text("Unknown", bundle: .module)
        }
    }
}

/// A code another device of ours signs in with, no password typed there;
/// the two devices' keys come out verified for each other. Asked once per
/// visit: the code stays good on the server until used or expired.
private struct LinkDeviceView: View {
    let jid: String
    let client: AccountsClient
    @State private var link: String?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if let link {
                    QRCodeView(link)
                        .frame(maxWidth: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Sign-in code", bundle: .module))
                    ShareLink(item: link) { Label { Text("Share Link", bundle: .module) } icon: { Image(systemName: "square.and.arrow.up") } }
                } else if let problem {
                    Text(verbatim: problem).foregroundStyle(.negative)
                } else {
                    HStack { ProgressView(); Text("Asking the server for a code…", bundle: .module) }
                }
            } footer: {
                Text("On the new device choose Sign in from another device and scan this code. Anyone with the code can sign in as you: show it only to your own device.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Link a Device", bundle: .module))
        .task {
            do { link = try await client.linkDevice(jid) } catch { problem = error.localizedDescription }
        }
    }
}

/// Where the account is signed in: the clients the server lists, connected
/// ones first, else the devices online now.
/// ponytail: a list to read, as anotherim-js has it; ending a session (`clients revoke`) waits.
private struct SessionsView: View {
    let jid: String
    let client: AccountsClient
    @State private var sessions: [AccountSession]?

    var body: some View {
        List {
            if let sessions {
                ForEach(sessions.sorted { $0.connected && !$1.connected }) { session in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(verbatim: session.name).font(.listTitle)
                            if session.connected { Tag(Text("Online", bundle: .module), style: .tinted(.positive)) }
                        }
                        if let seen = session.lastSeen, !session.connected {
                            Text("Last seen \(TimeText().lastSeen(seen))", bundle: .module).font(.footnote).foregroundStyle(.secondary)
                        }
                        if !session.address.isEmpty {
                            Text(verbatim: session.address).font(.footnote.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text("Sessions", bundle: .module))
        .task { sessions = await client.sessions(jid) }
    }
}

/// Every field of our vCard a person sets, and who may read it; the picture
/// and the name above are the account page's. Several emails or phones: one a line.
private struct ProfileEditor: View {
    let jid: String
    let client: AccountsClient
    @State private var profile: Profile?
    @State private var saved: Profile?
    @State private var problem: String?
    @State private var isSaving = false

    var body: some View {
        Form {
            if let binding = Binding($profile) {
                Section {
                    field("Full Name", binding.fullName)
                    field("Pronouns", binding.pronouns)
                    TextField(text: binding.about, axis: .vertical) { Text("Bio", bundle: .module) }.lineLimit(2...6)
                }
                Section {
                    lines("Email", binding.emails)
                    lines("Phone", binding.phones)
                    field("Website", binding.website)
                }
                Section {
                    field("Organization", binding.organization)
                    field("Title", binding.title)
                    field("City", binding.locality)
                    field("Country", binding.country)
                    TextField(text: binding.birthday, prompt: Text(verbatim: "YYYY-MM-DD")) { Text("Birthday", bundle: .module) }
                }
                Section {
                    Picker(selection: binding.everyone) {
                        Text("Contacts", bundle: .module).tag(false)
                        Text("Everyone", bundle: .module).tag(true)
                    } label: {
                        Text("Who Can See It", bundle: .module)
                    }
                } footer: {
                    if let problem { Text(verbatim: problem).foregroundStyle(.negative) }
                }
            } else if let problem {
                Text(verbatim: problem).foregroundStyle(.negative)
            } else {
                ProgressView()
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Profile", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) { Text("Save", bundle: .module) }
                    .disabled(profile == nil || profile == saved || isSaving)
                    .accessibilityIdentifier("settings.profile.save")
            }
        }
        .task {
            do {
                profile = try await client.profile(jid)
                saved = profile
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func field(_ title: LocalizedStringKey, _ text: Binding<String>) -> some View {
        TextField(text: text) { Text(title, bundle: .module) }.labeled(Text(title, bundle: .module))
    }

    private func lines(_ title: LocalizedStringKey, _ list: Binding<[String]>) -> some View {
        TextField(text: Binding(
            get: { list.wrappedValue.joined(separator: "\n") },
            set: { list.wrappedValue = $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
        ), axis: .vertical) { Text(title, bundle: .module) }
        .labeled(Text(title, bundle: .module))
    }

    private func save() {
        guard var profile else { return }
        profile.emails = profile.emails.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        profile.phones = profile.phones.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await client.saveProfile(jid, profile)
                self.profile = profile
                saved = profile
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// The gateways the account's server offers (Telegram, Matrix, SMS…): linked
/// or not; each opens its page.
private struct GatewaysView: View {
    let jid: String
    let client: AccountsClient
    @State private var gateways: [Gateway]?

    var body: some View {
        List {
            if let gateways {
                if gateways.isEmpty {
                    Text("Your server offers no gateways to other networks.", bundle: .module).foregroundStyle(.secondary)
                }
                ForEach(gateways) { gateway in
                    NavigationLink { GatewayPage(jid: jid, gateway: gateway, client: client) } label: {
                        LabeledContent {
                            if gateway.linked { Tag(Text("Linked", bundle: .module), style: .tinted(.positive)) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: gateway.name)
                                if gateway.name != gateway.jid {
                                    Text(verbatim: gateway.jid).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text("Other Networks", bundle: .module))
        .task { gateways = await client.gateways(jid) }
    }
}

/// Linking the account to one gateway: the service's words and form (a
/// phone number, a code, a QR code to scan with the other app), Link, then
/// its next form until it says done; once linked, Unlink.
private struct GatewayPage: View {
    let jid: String
    let gateway: Gateway
    let client: AccountsClient
    @State private var step: GatewayStep?
    @State private var answers: [String: [String]] = [:]
    @State private var problem: String?
    @State private var isWorking = false
    @State private var confirmingUnlink = false

    var body: some View {
        Form {
            if let step {
                if step.linked {
                    Section {
                        Label { Text("Linked", bundle: .module) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.positive) }
                        Button(role: .destructive) { confirmingUnlink = true } label: { Text("Unlink", bundle: .module) }
                    } footer: {
                        Text("Unlinking removes its people from your contacts.", bundle: .module)
                    }
                } else {
                    if !step.instructions.isEmpty {
                        Section { Text(verbatim: step.instructions) }
                    }
                    if let form = step.form {
                        Section {
                            DataFormView(fields: form.fields, answers: $answers)
                        } footer: {
                            if !step.error.isEmpty { Text(verbatim: step.error).foregroundStyle(.negative) }
                        }
                    }
                }
            } else if problem == nil {
                ProgressView()
            }
            if let problem {
                Text(verbatim: problem).foregroundStyle(.negative)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(verbatim: gateway.name))
        .disabled(isWorking)
        .toolbar {
            if let step, !step.linked, step.form != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: link) { Text("Link", bundle: .module) }
                        .accessibilityIdentifier("settings.gateway.link")
                }
            }
        }
        .confirmationDialog(Text("Unlink \(gateway.name)?", bundle: .module), isPresented: $confirmingUnlink, titleVisibility: .visible) {
            Button(role: .destructive, action: unlink) { Text("Unlink", bundle: .module) }
        }
        .task { await read() }
    }

    private func read() async {
        do {
            let next = try await client.gatewayStep(jid, gateway.jid)
            answers = Dictionary((next.form?.fields ?? []).map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
            step = next
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func link() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let next = try await client.linkGateway(jid, gateway.jid, answers)
                if let form = next.form { answers = Dictionary(form.fields.map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first }) }
                step = next.form == nil && next.error.isEmpty ? GatewayStep(linked: true) : next
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func unlink() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await client.unlinkGateway(jid, gateway.jid)
                await read()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
