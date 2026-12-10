import SwiftUI

/// Rooms with channels from the new-chat menu (anotherim-js views/muc2.ts `aim-muc2-join` and `aim-muc2-create`):
/// join one by its invite link, the card the link opens first (`muc2 preview`), then the native join with the
/// link's token; or make one on a MUC2 service of the account's server, from a template (a group, a team, a community).
struct Muc2JoinSheet: View {
    private enum Mode: Hashable {
        case join
        case create
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var store: Muc2Store
    /// with the account and the room once joined or made
    let onJoined: (BareJID, String) -> Void

    @State private var mode = Mode.join
    @State private var accounts: [BareJID] = []
    @State private var owner: BareJID?
    @State private var busy = false
    @State private var error: String?
    @State private var link = ""
    @State private var preview: TackyTypes.MuxPreview?
    @State private var previewTask: Task<Void, Never>?
    @State private var knocked = false
    @State private var service = ""
    @State private var name = ""
    @State private var details = ""
    @State private var template = "private-group"
    @State private var joinModel = "invite"
    @State private var isPublic = false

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
            onConfirm: { mode == .join ? join() : create() },
            content: {
                Section {
                    KitSegments(items: [
                        (id: Mode.join, title: String(localized: "Muc2.join.byLink", defaultValue: "Join by link")),
                        (id: Mode.create, title: String(localized: "Muc2.create.title", defaultValue: "Create"))
                    ], selection: $mode)
                    if accounts.count > 1 {
                        Picker(String(localized: "Rooms.account", defaultValue: "Account"), selection: Binding(get: { owner ?? accounts[0] }, set: { owner = $0 })) {
                            ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
                switch mode {
                case .join: joinForm
                case .create: createForm
                }
            }
        )
        .font(SharedStyle.Fonts.body)
        .disabled(busy)
        .task { await load() }
        .onChange(of: link) { _, _ in readPreview() }
        .onChange(of: owner) { _, _ in
            pickService()
            readPreview()
        }
        .onChange(of: mode) { _, _ in error = nil }
        .onChange(of: store.revision) { _, _ in pickService() }
    }

    private var canConfirm: Bool {
        guard owner != nil else { return false }
        switch mode {
        case .join: return parsed != nil && !knocked
        case .create: return !service.isEmpty && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    @ViewBuilder private var joinForm: some View {
        Section {
            TextField(String(localized: "Muc2.join.link", defaultValue: "Invite link"), text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            if !link.isEmpty, parsed == nil {
                Text(String(localized: "Muc2.join.invalid", defaultValue: "That is not an invite link"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
        if let preview {
            Section {
                Muc2LinkCard(preview: preview, room: parsed?.room ?? "")
            }
        }
        if knocked {
            Section {
                Label(String(localized: "Muc2.room.knockSent", defaultValue: "Request sent"), systemImage: "clock")
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    @ViewBuilder private var createForm: some View {
        if let owner, let services = creatable(owner) {
            if services.isEmpty {
                Section {
                    SettingsQuietRow(text: String(localized: "Muc2.create.noService", defaultValue: "Your server has no service for rooms with channels"))
                }
            } else {
                Section {
                    if services.count > 1 {
                        Picker(String(localized: "Muc2.create.server", defaultValue: "Server"), selection: $service) {
                            ForEach(services, id: \.jid) { Text(($0.name ?? "").isEmpty ? $0.jid : $0.name ?? "").tag($0.jid) }
                        }
                    }
                    TextField(String(localized: "Muc2.channel.name", defaultValue: "Name"), text: $name)
                    TextField(String(localized: "Muc2.create.description", defaultValue: "Description (optional)"), text: $details, axis: .vertical)
                }
                Section {
                    Picker(String(localized: "Muc2.create.template", defaultValue: "Channels"), selection: $template) {
                        Text(String(localized: "Muc2.template.group", defaultValue: "Group: one channel")).tag("private-group")
                        Text(String(localized: "Muc2.template.team", defaultValue: "Team: general, random, voice")).tag("team")
                        Text(String(localized: "Muc2.template.community", defaultValue: "Community: general, announcements, random, voice")).tag("community")
                    }
                    Picker(String(localized: "Muc2.settings.whoJoins", defaultValue: "Who can join"), selection: $joinModel) {
                        ForEach(["open", "knock", "invite"], id: \.self) { model in
                            Text(Muc2DefaultRules.joinModel(model)).tag(model)
                        }
                    }
                    Toggle(String(localized: "Muc2.create.public", defaultValue: "Listed publicly"), isOn: $isPublic)
                }
            }
        } else {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// the services that let the account make a room
    private func creatable(_ owner: BareJID) -> [TackyTypes.MuxService]? {
        store.services(owner)?.filter { $0.mayCreate != false }
    }

    private func load() async {
        let records = (try? await env.accounts()) ?? []
        accounts = records.filter(\.enabled).map(\.bareJID)
        owner = owner ?? accounts.first
        pickService()
    }

    private func pickService() {
        guard let owner, let services = creatable(owner) else { return }
        if !services.contains(where: { $0.jid == service }) { service = services.first?.jid ?? "" }
    }

    /// the card a link opens, asked 400 ms after the typing stops
    private func readPreview() {
        previewTask?.cancel()
        preview = nil
        knocked = false
        error = nil
        guard let parsed, let owner else { return }
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do {
                let card = try await store.preview(owner, room: parsed.room, token: parsed.token)
                if !Task.isCancelled { preview = card }
            } catch {
                if !Task.isCancelled { self.error = ErrorText.message(error) }
            }
        }
    }

    private func join() {
        guard let parsed, let owner else { return }
        busy = true
        error = nil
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
        error = nil
        Task {
            do {
                let room = try await store.create(
                    owner, service: service, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    description: details.trimmingCharacters(in: .whitespacesAndNewlines),
                    isPublic: isPublic, joinModel: joinModel, template: template
                )
                dismiss()
                onJoined(owner, room)
            } catch {
                self.error = ErrorText.message(error)
            }
            busy = false
        }
    }
}

/// The card an invite link opens before the join: the room's name, its description, how many are in, who invited.
private struct Muc2LinkCard: View {
    let preview: TackyTypes.MuxPreview
    let room: String

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            Text((preview.name ?? "").isEmpty ? room : preview.name ?? "")
                .font(SharedStyle.Fonts.headline)
                .foregroundStyle(SharedStyle.Colors.Text.main)
            if let text = preview.description, !text.isEmpty {
                Text(text)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            if !footnote.isEmpty {
                Text(footnote)
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footnote: String {
        var parts: [String] = []
        if let members = preview.members { parts.append(String(localized: "Muc2.room.members", defaultValue: "\(members) members")) }
        if let inviter = preview.inviter, !inviter.isEmpty { parts.append(String(localized: "Muc2.join.invitedBy", defaultValue: "Invited by \(inviter)")) }
        return parts.joined(separator: " · ")
    }
}
