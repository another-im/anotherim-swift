import SwiftUI
import UIKit

/// A new password typed twice: for the change at the server (XEP-0077) or the copy this device keeps. Cancel and
/// the confirming word in the bar, the mismatch said red under the fields.
struct AccountPasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""

    let title: String
    let footer: String?
    let submit: (String) -> Void

    init(title: String, footer: String? = nil, submit: @escaping (String) -> Void) {
        self.title = title
        self.footer = footer
        self.submit = submit
    }

    var body: some View {
        KitFormSheet(
            title: title,
            confirmTitle: String(localized: .settingsAccountPasswordAction),
            canConfirm: !password.isEmpty && password == confirmation,
            onCancel: { dismiss() },
            onConfirm: { submit(password) },
            content: {
                Section {
                    SecureField(String(localized: .settingsAccountPasswordNew), text: $password)
                        .textContentType(.newPassword)
                    SecureField(String(localized: .settingsAccountPasswordConfirm), text: $confirmation)
                        .textContentType(.newPassword)
                        .onSubmit {
                            if !password.isEmpty, password == confirmation { submit(password) }
                        }
                } footer: {
                    if !confirmation.isEmpty, password != confirmation {
                        KitSectionNote(text: String(localized: .settingsAccountPasswordMismatch), isProblem: true)
                    } else if let footer {
                        KitSectionNote(text: footer)
                    }
                }
                .font(SharedStyle.Fonts.body)
            }
        )
    }
}

/// An account removed from this device that leaves folders behind: they go with it unless the tick is taken off.
struct AccountRemovalSheet: View {
    struct Folders: Identifiable {
        let count: Int
        var id: Int { count }
    }

    static var message: String {
        String(
            localized: "Settings.Account.removeLocal.cacheMessage",
            defaultValue: "This deletes its local cache: the message history, the files and the encryption keys on this device. The account stays on the server"
        )
    }

    @Environment(\.dismiss) private var dismiss
    @State private var takesFolders = true

    let folders: Folders
    let onRemove: (Bool) -> Void

    var body: some View {
        KitFormSheet(
            title: String(localized: "Settings.Account.removeLocal.sheet", defaultValue: "Remove account"),
            confirmTitle: String(localized: "Settings.Account.removeLocal.confirm", defaultValue: "Remove"),
            isDestructive: true,
            onCancel: { dismiss() },
            onConfirm: { onRemove(takesFolders) },
            content: {
                KitSection(note: Self.message) {
                    KitToggleRow(
                        title: String(localized: "Folder.leave.switch", defaultValue: "Remove this account's folders from this device"),
                        subtitle: String(localized: "Folder.leave.count", defaultValue: "\(folders.count) folders. The account keeps them for its other devices"),
                        isOn: $takesFolders
                    )
                }
            }
        )
    }
}

/// An account's WebSocket endpoint (`account set {websocket_url}`); empty is TCP, taken at the next connect.
struct AccountEndpointSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var value: String

    let error: (String) -> String?
    let submit: (String) -> Void

    init(current: String, error: @escaping (String) -> String?, submit: @escaping (String) -> Void) {
        _value = State(initialValue: current)
        self.error = error
        self.submit = submit
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: "Settings.Account.websocketUrl", defaultValue: "WebSocket URL"),
            confirmTitle: String(localized: .globalSave),
            canConfirm: error(value) == nil,
            onCancel: { dismiss() },
            onConfirm: { submit(value.trimmingCharacters(in: .whitespacesAndNewlines)) },
            content: {
                Section {
                    TextField(String(localized: "Login.Hint.websocketUrl", defaultValue: "wss://example.com/xmpp-websocket"), text: $value)
                        .font(SharedStyle.Fonts.body)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    if let message = error(value) {
                        KitSectionNote(text: message, isProblem: true)
                    } else {
                        KitSectionNote(text: String(
                            localized: "Settings.Account.websocketUrl.footer",
                            defaultValue: "Empty: connects over TCP. Applies at the next connect"
                        ))
                    }
                }
            }
        )
    }
}

/// Our show and status as a row: the presence dot, the status's line, the chevron; it opens `OwnStatusSheet`.
struct OwnStatusRow: View {
    @ObservedObject var model: OwnStatusModel
    let isEnabled: Bool
    @State private var showsSheet = false

    var body: some View {
        KitNavigationRow {
            showsSheet = true
        } label: {
            KitRow(title: model.line, showsChevron: true, leading: {
                SettingsIcon.status.tile
                    .overlay(alignment: .bottomTrailing) {
                        KitPresenceDot(show: model.show, ring: Color(.secondarySystemGroupedBackground))
                            .scaleEffect(0.8)
                            .offset(x: SharedStyle.Space.x4, y: SharedStyle.Space.x4)
                    }
            }, trailing: { EmptyView() })
        }
        .disabled(!isEnabled)
        .accessibilityIdentifier("ownStatus.row")
        .sharedSheet(isPresented: $showsSheet) {
            OwnStatusSheet(model: model)
        }
    }
}

/// Our status: the show (a dot and its word, the chosen one ticked), then one line of status, an emoji from the
/// grid before it; Set in the bar, Clear status when there is one. One status for all our devices.
struct OwnStatusSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: OwnStatusModel
    @State private var show: String
    @State private var emoji: String
    @State private var text: String

    init(model: OwnStatusModel) {
        self.model = model
        _show = State(initialValue: model.show)
        _emoji = State(initialValue: model.emoji)
        _text = State(initialValue: model.text)
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: "Presence.yourStatus", defaultValue: "Your status"),
            confirmTitle: String(localized: "Presence.set", defaultValue: "Set"),
            canConfirm: !model.isWorking,
            isWorking: model.isWorking,
            onCancel: { dismiss() },
            onConfirm: { submit(emoji: emoji, text: text) },
            content: { form }
        )
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var form: some View {
        Section {
            ForEach(OwnStatusModel.shows, id: \.self) { value in
                Button {
                    show = value
                } label: {
                    HStack(spacing: SharedStyle.Space.x12) {
                        KitPresenceDot(show: value, ring: .clear)
                        Text(OwnStatusModel.showText(value))
                            .font(SharedStyle.Fonts.body)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if show == value {
                            Image(systemName: "checkmark")
                                .font(SharedStyle.Fonts.body.weight(.semibold))
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                        }
                    }
                    .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(show == value ? .isSelected : [])
            }
        }
        Section {
            HStack(spacing: SharedStyle.Space.x12) {
                Button {
                    emoji = ""
                } label: {
                    Text(emoji.isEmpty ? "🙂" : emoji)
                        .font(SharedStyle.Fonts.title2)
                        .opacity(emoji.isEmpty ? 0.35 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(emoji.isEmpty
                    ? String(localized: "Presence.noEmoji", defaultValue: "No emoji")
                    : String(localized: "Presence.removeEmoji", defaultValue: "Remove the emoji"))
                TextField(String(localized: "Presence.statusPlaceholder", defaultValue: "What you are up to (optional)"), text: $text)
                    .font(SharedStyle.Fonts.body)
                    .submitLabel(.done)
                    .onSubmit { submit(emoji: emoji, text: text) }
                    .onChange(of: text) { _, value in
                        if value.count > 200 { text = String(value.prefix(200)) }
                    }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SharedStyle.Space.x4), count: 6), spacing: SharedStyle.Space.x4) {
                ForEach(OwnStatusModel.emoji, id: \.self) { value in
                    Button {
                        emoji = emoji == value ? "" : value
                    } label: {
                        Text(value)
                            .font(SharedStyle.Fonts.title2)
                            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                            .background(
                                RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous)
                                    .fill(emoji == value ? SharedStyle.Colors.Elements.active.opacity(0.18) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(emoji == value ? .isSelected : [])
                }
            }
            .padding(.vertical, SharedStyle.Space.x4)
        } header: {
            KitSectionTitle(text: String(localized: "Presence.status", defaultValue: "Status"))
        } footer: {
            if let error = model.errorMessage {
                KitSectionNote(text: error, isProblem: true)
            } else {
                KitSectionNote(text: String(localized: "Presence.status.footer", defaultValue: "One status for all your devices. Every XMPP app shows it"))
            }
        }
        if model.hasStatus {
            Section {
                KitActionRow(title: String(localized: "Presence.clearStatus", defaultValue: "Clear status"), role: .destructive) {
                    submit(emoji: "", text: "")
                }
                .disabled(model.isWorking)
            }
        }
    }

    private func submit(emoji: String, text: String) {
        Task {
            if await model.set(show: show, emoji: emoji, text: text) { dismiss() }
        }
    }
}

/// Everyone one account blocks (XEP-0191) and has hidden in a room: each with Unblock, Unblock all in red, Refresh;
/// the line for a server without blocking. Kept live by `BlockingStore`.
struct BlockedContactsScreen: View {
    @StateObject private var blocking: BlockingStore
    private let account: BareJID

    init(appEnv: AppEnvironment, account: BareJID) {
        _blocking = StateObject(wrappedValue: BlockingStore(appEnv: appEnv))
        self.account = account
    }

    var body: some View {
        let entries = blocking.entries(account: account)
        KitForm {
            Section {
                if blocking.isLoaded(account: account) {
                    if blocking.supported(account: account) || !entries.isEmpty {
                        blockedRows(entries)
                    } else {
                        SettingsQuietRow(text: String(localized: .settingsAccountBlockingUnsupported))
                    }
                } else if blocking.isLoading(account: account) {
                    SettingsQuietRow(text: String(localized: .settingsAccountBlockingLoading), isWorking: true)
                } else {
                    SettingsQuietRow(text: String(localized: .settingsAccountBlockingUnavailable))
                }
            }
            Section {
                KitActionRow(title: String(localized: .settingsAccountBlockingRefresh), isWorking: blocking.isLoading(account: account)) {
                    Task { await blocking.load(account: account) }
                }
                if !entries.isEmpty {
                    KitActionRow(title: String(localized: .settingsAccountBlockingUnblockAll), role: .destructive) {
                        Task { await blocking.unblockAll(account: account) }
                    }
                }
            }
        }
        .settingsPage(String(localized: .settingsAccountBlockingHeader))
        .task { await blocking.load(account: account) }
        .alert(
            .globalError,
            isPresented: Binding(get: { blocking.errorMessage != nil }, set: { if !$0 { blocking.errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(blocking.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func blockedRows(_ entries: [BlockedEntry]) -> some View {
        if entries.isEmpty {
            SettingsQuietRow(text: String(localized: .settingsAccountBlockingEmpty))
        } else {
            ForEach(entries) { entry in
                HStack(spacing: SharedStyle.Space.x12) {
                    Text(entry.title)
                        .font(SharedStyle.Fonts.body)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(String(localized: .settingsAccountBlockingUnblock)) {
                        Task { await blocking.unblock(entry, account: account) }
                    }
                    .buttonStyle(.borderless)
                    .tint(SharedStyle.Colors.Elements.active)
                }
                .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
            }
        }
    }
}
