import SwiftUI

/// Rooms with channels from the new-chat menu (anotherim-js views/muc2.ts
/// `aim-muc2-join` and `aim-muc2-create`): join one by its invite link --
/// the card the link opens first (`muc2 preview`), then the native join
/// with the link's token -- or make one on a MUC2 service of the account's
/// server, from a template (a private group, a team, a community).
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10).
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
    // Join by link
    @State private var link = ""
    @State private var preview: TackyTypes.Muc2Preview?
    @State private var knocked = false
    // Create
    @State private var service = ""
    @State private var name = ""
    @State private var description = ""
    @State private var template = "private-group"
    @State private var joinModel = "invite"
    @State private var isPublic = false

    private var parsed: (room: String, token: String)? {
        Muc2Rules.tokenOfLink(link)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("", selection: $mode) {
                    Text(String(localized: "Muc2.join.byLink", defaultValue: "Join by link")).tag(Mode.join)
                    Text(String(localized: "Muc2.create.title", defaultValue: "Create")).tag(Mode.create)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                if accounts.count > 1 {
                    Picker(String(localized: "Rooms.account", defaultValue: "Account"), selection: Binding(get: { owner ?? accounts[0] }, set: { owner = $0 })) {
                        ForEach(accounts, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                switch mode {
                case .join: joinForm
                case .create: createForm
                }
                if let error {
                    Text(error)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
            .navigationTitle(String(localized: "Muc2.sheet.title", defaultValue: "Room with channels"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    switch mode {
                    case .join:
                        Button(String(localized: "Muc2.room.join", defaultValue: "Join")) { join() }
                            .disabled(busy || parsed == nil || owner == nil || knocked)

                    case .create:
                        Button(String(localized: "Muc2.create", defaultValue: "Create")) { create() }
                            .disabled(busy || service.isEmpty || owner == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .task { await load() }
        .onChange(of: link) { _, _ in readPreview() }
        .onChange(of: owner) { _, _ in pickService() }
        .onChange(of: store.revision) { _, _ in pickService() }
    }

    @ViewBuilder private var joinForm: some View {
        SharedSection {
            TextField(String(localized: "Muc2.join.link", defaultValue: "Invite link"), text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !link.isEmpty, parsed == nil {
                Text(String(localized: "Muc2.join.invalid", defaultValue: "That is not an invite link"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
        if let preview {
            SharedSection {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text((preview.name ?? "").isEmpty ? parsed?.room ?? "" : preview.name ?? "")
                        .font(SharedStyle.Fonts.headline)
                    if let text = preview.description, !text.isEmpty {
                        Text(text).font(SharedStyle.Fonts.subheadline)
                    }
                    if let members = preview.members {
                        Text(String(localized: "Muc2.room.members", defaultValue: "\(members) members"))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    if let inviter = preview.inviter, !inviter.isEmpty {
                        Text(String(localized: "Muc2.join.invitedBy", defaultValue: "Invited by \(inviter)"))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
        }
        if knocked {
            Label(String(localized: "Muc2.room.knockSent", defaultValue: "Request sent"), systemImage: "clock")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }

    @ViewBuilder private var createForm: some View {
        if let owner, let services = store.creatable(owner) {
            if services.isEmpty {
                Text(String(localized: "Muc2.create.noService", defaultValue: "Your server has no service for rooms with channels"))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else {
                SharedSection {
                    if services.count > 1 {
                        Picker(String(localized: "Muc2.create.server", defaultValue: "Server"), selection: $service) {
                            ForEach(services, id: \.jid) { Text(($0.name ?? "").isEmpty ? $0.jid : $0.name ?? "").tag($0.jid) }
                        }
                    }
                    TextField(String(localized: "Muc2.channel.name", defaultValue: "Name"), text: $name)
                    TextField(String(localized: "Muc2.create.description", defaultValue: "Description (optional)"), text: $description)
                }
                SharedSection {
                    Picker(String(localized: "Muc2.create.template", defaultValue: "Channels"), selection: $template) {
                        Text(String(localized: "Muc2.template.group", defaultValue: "Group: one channel")).tag("private-group")
                        Text(String(localized: "Muc2.template.team", defaultValue: "Team: general, random, voice")).tag("team")
                        Text(String(localized: "Muc2.template.community", defaultValue: "Community: general, announcements, random, voice")).tag("community")
                    }
                    Picker(String(localized: "Muc2.create.whoJoins", defaultValue: "Who can join"), selection: $joinModel) {
                        Text(String(localized: "Muc2.joinModel.open", defaultValue: "Anyone can join")).tag("open")
                        Text(String(localized: "Muc2.joinModel.knock", defaultValue: "Ask to join")).tag("knock")
                        Text(String(localized: "Muc2.joinModel.invite", defaultValue: "Invite only")).tag("invite")
                    }
                    Toggle(String(localized: "Muc2.create.public", defaultValue: "Listed publicly"), isOn: $isPublic)
                }
            }
        } else {
            ProgressView()
        }
    }

    private func load() async {
        let records = (try? await env.accounts()) ?? []
        accounts = records.filter(\.enabled).map(\.bareJID)
        owner = owner ?? accounts.first
        pickService()
    }

    private func pickService() {
        guard let owner, let services = store.creatable(owner) else { return }
        if !services.contains(where: { $0.jid == service }) { service = services.first?.jid ?? "" }
    }

    private func readPreview() {
        preview = nil
        knocked = false
        error = nil
        guard let parsed, let owner else { return }
        Task {
            do {
                let card = try await store.preview(owner, room: parsed.room, token: parsed.token)
                if Muc2Rules.tokenOfLink(link)?.token == parsed.token { preview = card }
            } catch {
                self.error = XMPPError.from(error).message
            }
        }
    }

    private func join() {
        guard let parsed, let owner else { return }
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
                    isPublic: isPublic, joinModel: joinModel, template: template
                )
                dismiss()
                onJoined(owner, room)
            } catch {
                self.error = XMPPError.from(error).message
            }
            busy = false
        }
    }
}
