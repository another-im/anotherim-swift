import SwiftUI

/// An invite link to a room with channels (anotherim-js views/mux.ts `aim-mux-invite`): how long, how many
/// uses, into the whole room or one channel, as a member or (an owner's) as an admin, and a label to know it
/// by; then the link to share. The links made before are listed under the form, each with Revoke.
/// What the room's service allows (its policy's longest life and most uses) bounds the choices.
struct Muc2InviteForm: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: Muc2Store
    let owner: BareJID
    let room: String

    @State private var expire = 604_800
    @State private var uses = 0
    @State private var channel = ""
    @State private var admin = false
    @State private var label = ""
    @State private var made: TackyTypes.MuxInvite?
    @State private var links: [TackyTypes.MuxInvite]?
    @State private var revoking: Set<String> = []
    @State private var busy = false
    @State private var error: String?

    /// The expiry choice with no term of ours: the service's longest, or ten years where it has none.
    static let longest = -1
    static let tenYears = 315_360_000
    static let expiries = [3600, 86_400, 604_800, 2_592_000]
    static let useCounts = [0, 1, 5, 25]

    var body: some View {
        NavigationStack {
            Group {
                if let made {
                    Muc2InviteLinkView(link: Muc2InviteLink(made))
                } else {
                    form
                }
            }
            .navigationTitle(String(localized: "Muc2.invite.title", defaultValue: "Invite link"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if made == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: .globalCancel)) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Muc2.invite.make", defaultValue: "Make link"), action: make)
                            .disabled(busy)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(.globalOk) { dismiss() }
                    }
                }
            }
        }
        .task { await loadLinks() }
    }

    private var form: some View {
        let policy = store.policy(owner, room: room)
        let maxLife = policy?.inviteMaxLifetime ?? 0
        let maxUses = policy?.inviteMaxUses ?? 0
        let expiryChoices = Self.expiries.filter { maxLife == 0 || $0 < maxLife } + [Self.longest]
        let useChoices = Self.uses(maxUses)
        let textChannels = (store.channels(owner, room) ?? []).filter {
            ($0.kind ?? "text") == "text" && RoomAddress.room($0.jid).lowercased() != RoomAddress.room(room).lowercased()
        }
        return Form {
            SharedSection {
                Picker(String(localized: "Muc2.invite.expires.label", defaultValue: "Expires after"), selection: Binding(
                    get: { expiryChoices.contains(expire) ? expire : (expiryChoices.contains(604_800) ? 604_800 : Self.longest) },
                    set: { expire = $0 }
                )) {
                    ForEach(expiryChoices, id: \.self) { seconds in
                        Text(Self.expiryTitle(seconds, maxLife: maxLife)).tag(seconds)
                    }
                }
                Picker(String(localized: "Muc2.invite.uses", defaultValue: "Uses"), selection: Binding(
                    get: { useChoices.contains(uses) ? uses : useChoices[0] },
                    set: { uses = $0 }
                )) {
                    ForEach(useChoices, id: \.self) { count in
                        Text(count == 0 ? String(localized: "Muc2.invite.noLimit", defaultValue: "No limit") : "\(count)").tag(count)
                    }
                }
                if !textChannels.isEmpty {
                    Picker(String(localized: "Muc2.invite.opens", defaultValue: "Opens"), selection: $channel) {
                        Text(String(localized: "Muc2.invite.wholeRoom", defaultValue: "The whole room")).tag("")
                        ForEach(textChannels, id: \.jid) { channel in
                            Text(channel.name?.isEmpty == false ? channel.name ?? "" : channel.jid).tag(channel.jid)
                        }
                    }
                }
                if store.isOwner(owner, room) {
                    Toggle(String(localized: "Muc2.invite.admin", defaultValue: "Joins as an admin"), isOn: $admin)
                }
                TextField(String(localized: "Muc2.invite.labelField", defaultValue: "Label (optional)"), text: $label)
            }
            if let error {
                Text(error)
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
            if let links, !links.isEmpty {
                SharedSection(String(localized: "Muc2.invite.active", defaultValue: "Active links")) {
                    ForEach(links, id: \.id) { link in
                        linkRow(link)
                    }
                }
            }
        }
    }

    private func linkRow(_ link: TackyTypes.MuxInvite) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(link.label?.isEmpty == false ? link.label ?? "" : String(localized: "Muc2.invite.link", defaultValue: "Link"))
                    .font(SharedStyle.Fonts.callout)
                Text(Self.usage(link))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            Spacer()
            Button(String(localized: "Muc2.invite.revoke", defaultValue: "Revoke"), role: .destructive) {
                revoke(link.id ?? "")
            }
            .buttonStyle(.borderless)
            .disabled(revoking.contains(link.id ?? ""))
        }
    }

    // MARK: Words

    static func uses(_ maxUses: Int) -> [Int] {
        let allowed = useCounts.filter { maxUses == 0 || ($0 > 0 && $0 <= maxUses) }
        return allowed.isEmpty ? [1] : allowed
    }

    static func expiryTitle(_ seconds: Int, maxLife: Int) -> String {
        guard seconds == longest else {
            return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours], width: .wide))
        }
        return maxLife > 0
            ? String(localized: "Muc2.invite.longest", defaultValue: "Longest allowed")
            : String(localized: "Muc2.invite.never", defaultValue: "Never")
    }

    /// "2 of 5 used · until 3 Dec", or "4 uses".
    static func usage(_ link: TackyTypes.MuxInvite) -> String {
        let used = link.uses ?? 0
        var text = link.usesLeft.map {
            String(localized: "Muc2.invite.usedOf", defaultValue: "\(used) of \(used + $0) used")
        } ?? String(localized: "Muc2.invite.used", defaultValue: "\(used) uses")
        if let expire = link.expire, expire > 0 {
            let when = dateFromMicroseconds(expire).formatted(date: .abbreviated, time: .shortened)
            text += " · " + String(localized: "Muc2.invite.until", defaultValue: "until \(when)")
        }
        return text
    }

    // MARK: Acting

    private func loadLinks() async {
        links = (try? await store.liveInvites(owner, room: room)) ?? []
    }

    private func make() {
        let policy = store.policy(owner, room: room)
        let maxLife = policy?.inviteMaxLifetime ?? 0
        let lifetime = expire == Self.longest ? (maxLife > 0 ? maxLife : Self.tenYears) : expire
        let count = Self.uses(policy?.inviteMaxUses ?? 0).contains(uses) ? uses : Self.uses(policy?.inviteMaxUses ?? 0)[0]
        busy = true
        error = nil
        Task {
            do {
                made = try await store.invite(
                    owner, room: room, channel: channel, expire: lifetime, uses: count, admin: admin,
                    label: label.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            } catch {
                self.error = XMPPError.from(error).message
            }
            busy = false
        }
    }

    private func revoke(_ id: String) {
        guard !id.isEmpty else { return }
        revoking.insert(id)
        Task {
            do {
                try await store.revokeInvite(owner, room: room, id: id)
                links?.removeAll { $0.id == id }
            } catch {
                self.error = XMPPError.from(error).message
            }
            revoking.remove(id)
        }
    }
}
