import SwiftUI

/// Rooms with channels from the new-chat menu (anotherim-js views/muc2.ts `aim-muc2-join` and `aim-muc2-create`):
/// join one by its invite link (the card the link opens first, `muc2 preview`, then the native join with the
/// link's token), or make one on a service of the account's server from a template (a group, a team, a community).
struct Muc2JoinSheet: View {
    private enum Mode: Hashable {
        case join
        case create
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var store: Muc2Store
    let onJoined: (BareJID, String) -> Void

    @State private var mode = Mode.join
    @State private var accounts: [BareJID] = []
    @State private var owner: BareJID?
    @State private var busy = false
    @State private var error: String?
    // join by link
    @State private var link = ""
    @State private var preview: TackyTypes.MuxPreview?
    @State private var previewTask: Task<Void, Never>?
    @State private var knocked = false
    // create
    @State private var service = ""
    @State private var name = ""
    @State private var description = ""
    @State private var template = "private-group"
    @State private var joinModel = "invite"
    @State private var isPublic = false
    @State private var isEncrypted = true
    @State private var otherwise: Muc2MadeOtherwise?

    private var parsed: (room: String, token: String)? {
        Muc2Rules.tokenOfLink(link)
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: "Muc2.sheet.title", defaultValue: "Room with channels"),
            confirmTitle: mode == .join ? String(localized: "Muc2.room.join", defaultValue: "Join") : String(localized: "Muc2.create", defaultValue: "Create"),
            canConfirm: canConfirm,
            isWorking: busy,
            error: error,
            onCancel: { dismiss() },
            onConfirm: { if mode == .join { join() } else { create() } },
            content: {
                Section {
                    KitSegments(items: [
                        (id: Mode.join, title: String(localized: "Muc2.join.byLink", defaultValue: "Join by link")),
                        (id: Mode.create, title: String(localized: "Muc2.create.title", defaultValue: "Create"))
                    ], selection: $mode)
                }
                if accounts.count > 1 {
                    Section { accountPicker }
                }
                switch mode {
                case .join: joinForm
                case .create: createForm
                }
            }
        )
        .alert(otherwise?.localizedDescription ?? "", isPresented: Binding(get: { otherwise != nil }, set: { if !$0 { otherwise = nil } }), presenting: otherwise) { made in
            Button(String(localized: "Kit.close", defaultValue: "Close"), role: .cancel) { dismiss() }
            if case .room(let room, _) = made, let owner {
                Button(String(localized: "Muc2.made.open", defaultValue: "Open")) {
                    dismiss()
                    onJoined(owner, room)
                }
            }
        }
        .task { await load() }
        .onChange(of: link) { old, new in readPreview(after: Muc2Rules.previewPause(from: old, to: new)) }
        .onChange(of: owner) { _, _ in pickService() }
        .onChange(of: store.revision) { _, _ in pickService() }
    }

    private var canConfirm: Bool {
        switch mode {
        case .join: parsed != nil && owner != nil && !knocked
        case .create: !service.isEmpty && owner != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private var accountPicker: some View {
        let current = owner ?? accounts[0]
        return KitPickerRow(
            title: String(localized: "Rooms.account", defaultValue: "Account"),
            value: current.rawValue,
            selection: Binding(get: { current }, set: { owner = $0 }),
            leading: { KitAvatar(avatars: env.avatars, jid: current, account: current, size: .extraSmall) },
            options: {
                ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
            }
        )
    }

    @ViewBuilder private var joinForm: some View {
        Section {
            TextField(String(localized: "Muc2.join.link", defaultValue: "Invite link"), text: $link)
                .font(SharedStyle.Fonts.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !link.isEmpty, parsed == nil {
                Text(String(localized: "Muc2.join.invalid", defaultValue: "That is not an invite link"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
        if let preview {
            Section {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text((preview.name ?? "").isEmpty ? parsed?.room ?? "" : preview.name ?? "")
                        .font(SharedStyle.Fonts.headline)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    if let text = preview.description, !text.isEmpty {
                        Text(text)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                    if let members = preview.members {
                        Text(String(localized: "Muc2.room.members", defaultValue: "\(members) members"))
                            .font(SharedStyle.Fonts.footnote)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    if let inviter = preview.inviter, !inviter.isEmpty {
                        Text(String(localized: "Muc2.join.invitedBy", defaultValue: "Invited by \(inviter)"))
                            .font(SharedStyle.Fonts.footnote)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        if knocked {
            Section {
                Label(String(localized: "Muc2.room.knockSent", defaultValue: "Request sent"), systemImage: "clock")
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    @ViewBuilder private var createForm: some View {
        if let owner, let services = store.creatable(owner) {
            if services.isEmpty {
                Section {
                    Text(String(localized: "Muc2.create.noService", defaultValue: "Your server has no service for rooms with channels"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } else {
                Section {
                    if services.count > 1 {
                        KitPickerRow(
                            title: String(localized: "Muc2.create.server", defaultValue: "Server"),
                            value: services.first { $0.jid == service }.map(Self.serviceTitle) ?? service,
                            selection: $service,
                            leading: { EmptyView() },
                            options: {
                                ForEach(services, id: \.jid) { Text(Self.serviceTitle($0)).tag($0.jid) }
                            }
                        )
                    }
                    TextField(String(localized: "Muc2.channel.name", defaultValue: "Name"), text: $name)
                        .font(SharedStyle.Fonts.body)
                    TextField(String(localized: "Muc2.create.description", defaultValue: "Description (optional)"), text: $description)
                        .font(SharedStyle.Fonts.body)
                }
                Section {
                    KitPickerRow(
                        title: String(localized: "Muc2.create.template", defaultValue: "Channels"),
                        value: Self.templateTitle(template),
                        selection: $template,
                        leading: { EmptyView() },
                        options: {
                            ForEach(["private-group", "team", "community"], id: \.self) { Text(Self.templateTitle($0)).tag($0) }
                        }
                    )
                    KitPickerRow(
                        title: String(localized: "Muc2.create.whoJoins", defaultValue: "Who can join"),
                        value: Self.joinModelTitle(joinModel),
                        selection: $joinModel,
                        leading: { EmptyView() },
                        options: {
                            ForEach(["open", "knock", "invite"], id: \.self) { Text(Self.joinModelTitle($0)).tag($0) }
                        }
                    )
                    KitToggleRow(title: String(localized: "Muc2.create.public", defaultValue: "Listed publicly"), isOn: $isPublic)
                }
                if isEncryptable {
                    KitSection(note: isEncrypted
                        ? String(localized: "Muc2.create.encryption.on", defaultValue: "End-to-end encrypted; members see each other’s addresses")
                        : String(localized: "Muc2.create.encryption.off", defaultValue: "The server and everyone let in can read it. Can’t be changed later")) {
                        KitToggleRow(title: String(localized: "Muc2.create.encryption", defaultValue: "Encryption"), isOn: $isEncrypted)
                    }
                }
            }
        } else {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var isEncryptable: Bool {
        let policy = owner.flatMap { store.creatable($0) }?.first { $0.jid == service }?.policy
        return Muc2Rules.isLobbyEncryptable(policy, template: template, joinModel: joinModel, isPublic: isPublic)
    }

    private static func serviceTitle(_ service: TackyTypes.MuxService) -> String {
        (service.name ?? "").isEmpty ? service.jid : service.name ?? ""
    }

    private static func templateTitle(_ template: String) -> String {
        switch template {
        case "team": String(localized: "Muc2.template.team", defaultValue: "Team: general, random, voice")
        case "community": String(localized: "Muc2.template.community", defaultValue: "Community: general, announcements, random, voice")
        default: String(localized: "Muc2.template.group", defaultValue: "Group: one channel")
        }
    }

    private static func joinModelTitle(_ model: String) -> String {
        switch model {
        case "open": String(localized: "Muc2.joinModel.open", defaultValue: "Anyone can join")
        case "knock": String(localized: "Muc2.joinModel.knock", defaultValue: "Ask to join")
        default: String(localized: "Muc2.joinModel.invite", defaultValue: "Invite only")
        }
    }

    private func load() async {
        accounts = (try? await env.enabledAccounts()) ?? []
        owner = owner ?? accounts.first
        pickService()
    }

    private func pickService() {
        guard let owner, let services = store.creatable(owner) else { return }
        if !services.contains(where: { $0.jid == service }) { service = services.first?.jid ?? "" }
    }

    private func readPreview(after pause: Duration?) {
        previewTask?.cancel()
        preview = nil
        knocked = false
        error = nil
        guard let pause, let parsed, let owner else { return }
        previewTask = Task {
            do {
                try await Task.sleep(for: pause)
                let card = try await store.preview(owner, room: parsed.room, token: parsed.token)
                if !Task.isCancelled { preview = card }
            } catch {
                if !Task.isCancelled { self.error = ErrorText.message(error) }
            }
        }
    }

    private func join() {
        guard let parsed, let owner else { return }
        previewTask?.cancel()
        busy = true
        Task {
            switch await store.join(owner, room: parsed.room, token: parsed.token) {
            case .joined:
                dismiss()
                onJoined(owner, RoomAddress.room(parsed.room))

            case .knocked:
                knocked = true

            case .refused(let why):
                error = why
            }
            busy = false
        }
    }

    private func create() {
        guard let owner else { return }
        busy = true
        Task {
            do {
                let room = try await store.create(
                    owner, service: service, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                    isPublic: isPublic, joinModel: joinModel, template: template,
                    encryption: isEncryptable ? (isEncrypted ? "omemo" : "none") : nil
                )
                dismiss()
                onJoined(owner, room)
            } catch let made as Muc2MadeOtherwise {
                otherwise = made
            } catch {
                self.error = ErrorText.message(error)
            }
            busy = false
        }
    }
}
