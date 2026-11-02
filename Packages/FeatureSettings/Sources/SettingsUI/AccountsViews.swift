import AnotherComponents
import AnotherDesign
import AnotherModels
import SettingsCore
import SwiftUI

/// The accounts on the settings root: each with its connection, opening its page.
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
                        AvatarView(Avatar(name: account.name, jid: account.jid), size: AvatarSize.list)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: account.name).font(.listTitle)
                            Text(verbatim: account.jid).font(.listPreview).foregroundStyle(.secondary)
                            ConnectionLabel(connection: account.connection)
                        }
                    }
                }
                .accessibilityIdentifier("settings.account.\(account.jid)")
            }
            if let onAdd {
                Button(action: onAdd) { row("Add Account", "person.badge.plus") }
                    .accessibilityIdentifier("settings.addAccount")
            }
        } header: {
            Text("Accounts", bundle: .module)
        }
        .task { await model.watch() }
    }
}

/// An account's connection in a word, coloured as the old list had it.
struct ConnectionLabel: View {
    let connection: Account.Connection

    var body: some View {
        text.font(.listMeta).foregroundStyle(color)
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

/// One account: profile, status, connection, and the ways to remove it.
struct AccountView: View {
    @State private var model: AccountModel
    let client: AccountsClient
    let security: ((String) -> AnyView)?
    @Environment(\.dismiss) private var dismiss
    @State private var confirming: Confirmation?

    private enum Confirmation: Identifiable {
        case clearHistory, remove, delete
        var id: Self { self }
    }

    init(model: AccountModel, client: AccountsClient, security: ((String) -> AnyView)?) {
        _model = State(initialValue: model)
        (self.client, self.security) = (client, security)
    }

    var body: some View {
        Form {
            if let details = model.details {
                profile(details)
                status(details)
                connection(details)
                Section {
                    NavigationLink { BlockedView(model: BlockedModel(jid: model.jid, client: client)) } label: {
                        row("Blocked Contacts", "hand.raised.slash")
                    }
                    NavigationLink { ServerView(jid: model.jid, client: client) } label: {
                        row("Server", "server.rack")
                    }
                    if let security {
                        NavigationLink { SecurityPage(jid: model.jid, make: security).equatable() } label: { row("Keys and Certificates", "lock.shield") }
                            .accessibilityIdentifier("settings.account.security")
                    }
                }
                actions(details)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(verbatim: model.details?.account.name ?? model.jid))
        .disabled(model.isWorking)
        .task { await model.watch() }
        .onChange(of: model.isGone) { _, gone in if gone { dismiss() } }
        .alert(Text("Not changed", bundle: .module), isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .alert(Text("You will be logged out", bundle: .module), isPresented: $model.pendingDisable) {
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button(role: .destructive) { Task { await model.confirmDisable() } } label: { Text("Disable Account", bundle: .module) }
        } message: {
            Text("Disabling the last active account will return you to the welcome screen.", bundle: .module)
        }
    }

    // MARK: Sections

    private func profile(_ details: AccountDetails) -> some View {
        Section {
            HStack {
                Spacer()
                EditableAvatar(
                    Avatar(name: details.account.name, jid: model.jid, image: model.avatar.flatMap(Image.init(data:))),
                    size: AvatarSize.profile,
                    onPick: { data in Task { await model.publishAvatar(data) } },
                    onRemove: model.avatar == nil ? nil : { Task { await model.clearAvatar() } }
                )
                .disabled(!details.isOnline)
                Spacer()
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            LabeledContent {
                TextField(text: $model.nicknameDraft, prompt: Text(verbatim: details.account.name)) {
                    Text("Name", bundle: .module)
                }
                .multilineTextAlignment(.trailing)
                .onSubmit { Task { await model.saveNickname() } }
                .disabled(!details.isOnline)
            } label: {
                Text("Name", bundle: .module)
            }
            if model.isNicknameChanged {
                Button { Task { await model.saveNickname() } } label: { Text("Save Name", bundle: .module) }
            }
            LabeledContent {
                Text(verbatim: model.jid).textSelection(.enabled)
            } label: {
                Text("Address", bundle: .module)
            }
        } footer: {
            if !details.isOnline {
                Text("Enable this account and wait for it to connect before editing the profile.", bundle: .module)
            }
        }
    }

    private func status(_ details: AccountDetails) -> some View {
        Section {
            TextField(text: $model.statusDraft, prompt: Text("Status", bundle: .module), axis: .vertical) {
                Text("Status", bundle: .module)
            }
            if model.isStatusChanged {
                Button { Task { await model.saveStatus() } } label: { Text("Save Status", bundle: .module) }
            }
        } header: {
            Text("Current status", bundle: .module)
        } footer: {
            Text("Used for your current presence when online and as the initial presence after reconnecting.", bundle: .module)
        }
    }

    private func connection(_ details: AccountDetails) -> some View {
        Section {
            Toggle(isOn: Binding(get: { details.enabled }, set: { on in Task { await model.setEnabled(on) } })) {
                Text("Enabled", bundle: .module)
            }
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
            NavigationLink { PasswordForm(model: model, atServer: true) } label: { Text("Change Password", bundle: .module) }
                .disabled(!details.isOnline)
            NavigationLink { PasswordForm(model: model, atServer: false) } label: { Text("Stored Password", bundle: .module) }
        } header: {
            Text("Account", bundle: .module)
        }
    }

    private func actions(_ details: AccountDetails) -> some View {
        Section {
            confirmed(.clearHistory) { Text("Clear local message history", bundle: .module) }
            confirmed(.remove) { Text("Remove account from this device", bundle: .module) }
            confirmed(.delete) { Text("Delete account from server", bundle: .module) }
                .disabled(!details.isOnline)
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
                SecureField(text: $password) { Text("New password", bundle: .module) }
                    .textContentType(.newPassword)
                SecureField(text: $repeated) { Text("Confirm new password", bundle: .module) }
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

    var body: some View {
        Form {
            switch model.state {
            case .loading:
                ProgressView()

            case .unsupported:
                Text("The server does not support XMPP blocking.", bundle: .module).foregroundStyle(.secondary)

            case .loaded(let jids) where jids.isEmpty:
                Text("No blocked contacts", bundle: .module).foregroundStyle(.secondary)

            case .loaded(let jids):
                Section {
                    ForEach(jids, id: \.self) { jid in
                        LabeledContent {
                            Button { Task { await model.unblock([jid]) } } label: { Text("Unblock", bundle: .module) }
                        } label: {
                            Text(verbatim: jid)
                        }
                    }
                }
                Section {
                    Button(role: .destructive) { Task { await model.unblock(nil) } } label: { Text("Unblock all", bundle: .module) }
                }
            }
        }
        .formStyle(.grouped)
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
                    if !info.os.isEmpty { LabeledContent { Text(verbatim: info.os) } label: { Text("Operating system", bundle: .module) } }
                    if !info.endpoint.isEmpty { LabeledContent { Text(verbatim: info.endpoint) } label: { Text("Connected endpoint", bundle: .module) } }
                    LabeledContent { push(info.push) } label: { Text("Push notifications", bundle: .module) }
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
                        Text("Server identities", bundle: .module)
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
                    Text("Server capabilities", bundle: .module)
                }
            } else if let error {
                Text(verbatim: error).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Server", bundle: .module))
        .task {
            do {
                info = try await client.server(jid)
            } catch {
                self.error = error.localizedDescription
            }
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
