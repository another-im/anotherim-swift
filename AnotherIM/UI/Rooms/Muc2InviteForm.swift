import SwiftUI
import UIKit

/// An invite link to a room with channels (anotherim-js views/mux.ts `aim-mux-invite`): how long, how many
/// uses, into the whole room or one channel, as a member or (an owner's) as an admin, and a label to know it
/// by; the link just made on top with Share… and Copy link; the links made before under the form, each with
/// Revoke. What the room's service allows (its policy's longest life and most uses) bounds the choices.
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
    @State private var didCopy = false
    @State private var error: String?

    /// the expiry choice with no term of ours: the service's longest, or ten years where it has none
    static let longest = -1
    static let tenYears = 315_360_000
    static let expiries = [3600, 86_400, 604_800, 2_592_000]
    static let useCounts = [0, 1, 5, 25]

    var body: some View {
        KitForm {
            if let made, let link = made.uri, !link.isEmpty {
                madeSection(made, link: link)
            }
            formSection
            if let error, !error.isEmpty {
                Section { KitFormError(text: error) }
            }
            linksSection
        }
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Muc2.invite.title", defaultValue: "Invite link"), close: { dismiss() })
        .task { await loadLinks() }
    }

    private func madeSection(_ made: TackyTypes.MuxInvite, link: String) -> some View {
        KitSection(
            title: String(localized: "Muc2.invite.link", defaultValue: "Link"),
            note: (made.expire ?? 0) > 0
                ? String(localized: "Muc2.invite.expires", defaultValue: "Expires \(dateFromMicroseconds(made.expire ?? 0).formatted(date: .abbreviated, time: .shortened))")
                : nil
        ) {
            Text(link)
                .kitNoHyphens()
                .font(SharedStyle.Fonts.callout.monospaced())
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .textSelection(.enabled)
            if let url = URL(string: link) {
                ShareLink(item: url) {
                    Label(String(localized: "Muc2.invite.share", defaultValue: "Share…"), systemImage: "square.and.arrow.up")
                        .font(SharedStyle.Fonts.body)
                }
            }
            Button {
                UIPasteboard.general.string = link
                didCopy = true
            } label: {
                Label(
                    didCopy ? String(localized: "Muc2.invite.copied", defaultValue: "Copied") : String(localized: "Muc2.invite.copy", defaultValue: "Copy link"),
                    systemImage: didCopy ? "checkmark" : "doc.on.doc"
                )
                .font(SharedStyle.Fonts.body)
            }
        }
    }

    private var formSection: some View {
        let policy = store.policy(owner, room: room)
        let maxLife = policy?.inviteMaxLifetime ?? 0
        let maxUses = policy?.inviteMaxUses ?? 0
        let expiryChoices = Self.expiries.filter { maxLife == 0 || $0 < maxLife } + [Self.longest]
        let useChoices = Self.uses(maxUses)
        let textChannels = (store.channels(owner, room) ?? []).filter {
            ($0.kind ?? "text") == "text" && RoomAddress.room($0.jid).lowercased() != RoomAddress.room(room).lowercased()
        }
        let expiry = expiryChoices.contains(expire) ? expire : (expiryChoices.contains(604_800) ? 604_800 : Self.longest)
        let count = useChoices.contains(uses) ? uses : useChoices[0]
        return KitSection(title: String(localized: "Muc2.invite.new", defaultValue: "New link")) {
            KitPickerRow(
                title: String(localized: "Muc2.invite.expires.label", defaultValue: "Expires after"),
                value: Self.expiryTitle(expiry, maxLife: maxLife),
                selection: Binding(get: { expiry }, set: { expire = $0 }),
                leading: { EmptyView() },
                options: {
                    ForEach(expiryChoices, id: \.self) { seconds in
                        Text(Self.expiryTitle(seconds, maxLife: maxLife)).tag(seconds)
                    }
                }
            )
            KitPickerRow(
                title: String(localized: "Muc2.invite.uses", defaultValue: "Uses"),
                value: Self.useTitle(count),
                selection: Binding(get: { count }, set: { uses = $0 }),
                leading: { EmptyView() },
                options: {
                    ForEach(useChoices, id: \.self) { Text(Self.useTitle($0)).tag($0) }
                }
            )
            if !textChannels.isEmpty {
                KitPickerRow(
                    title: String(localized: "Muc2.invite.opens", defaultValue: "Opens"),
                    value: textChannels.first { $0.jid == channel }.map(Self.channelTitle)
                        ?? String(localized: "Muc2.invite.wholeRoom", defaultValue: "The whole room"),
                    selection: $channel,
                    leading: { EmptyView() },
                    options: {
                        Text(String(localized: "Muc2.invite.wholeRoom", defaultValue: "The whole room")).tag("")
                        ForEach(textChannels, id: \.jid) { Text(Self.channelTitle($0)).tag($0.jid) }
                    }
                )
            }
            if store.isOwner(owner, room) {
                KitToggleRow(title: String(localized: "Muc2.invite.admin", defaultValue: "Joins as an admin"), isOn: $admin)
            }
            TextField(String(localized: "Muc2.invite.labelField", defaultValue: "Label (optional)"), text: $label)
                .font(SharedStyle.Fonts.body)
            KitActionRow(title: String(localized: "Muc2.invite.make", defaultValue: "Make link"), systemImage: "link", isWorking: busy, action: make)
        }
    }

    @ViewBuilder private var linksSection: some View {
        if let links, !links.isEmpty {
            KitSection(title: String(localized: "Muc2.invite.active", defaultValue: "Active links")) {
                ForEach(links, id: \.id) { link in
                    linkRow(link)
                }
            }
        }
    }

    private func linkRow(_ link: TackyTypes.MuxInvite) -> some View {
        let id = link.id ?? ""
        return KitRow(
            title: link.label?.isEmpty == false ? link.label ?? "" : String(localized: "Muc2.invite.link", defaultValue: "Link"),
            subtitle: Self.usage(link),
            leading: { EmptyView() },
            trailing: {
                if revoking.contains(id) {
                    ProgressView()
                } else {
                    Button(String(localized: "Muc2.invite.revoke", defaultValue: "Revoke")) { revoke(id) }
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .buttonStyle(.borderless)
                        .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                }
            }
        )
        .accessibilityElement(children: .contain)
    }

    // MARK: Words

    static func uses(_ maxUses: Int) -> [Int] {
        let allowed = useCounts.filter { maxUses == 0 || ($0 > 0 && $0 <= maxUses) }
        return allowed.isEmpty ? [1] : allowed
    }

    static func useTitle(_ count: Int) -> String {
        count == 0 ? String(localized: "Muc2.invite.noLimit", defaultValue: "No limit") : String(count)
    }

    static func channelTitle(_ channel: TackyTypes.MuxChannel) -> String {
        channel.name?.isEmpty == false ? channel.name ?? "" : channel.jid
    }

    static func expiryTitle(_ seconds: Int, maxLife: Int) -> String {
        guard seconds == longest else {
            return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours], width: .wide))
        }
        return maxLife > 0
            ? String(localized: "Muc2.invite.longest", defaultValue: "Longest allowed")
            : String(localized: "Muc2.invite.never", defaultValue: "Never")
    }

    /// "2 of 5 used · until 3 Dec", or "4 uses"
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
        didCopy = false
        error = nil
        Task {
            do {
                made = try await store.invite(
                    owner, room: room, channel: channel, expire: lifetime, uses: count, admin: admin,
                    label: label.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                await loadLinks()
            } catch {
                self.error = ErrorText.message(error)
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
                if made?.id == id { made = nil }
            } catch {
                self.error = ErrorText.message(error)
            }
            revoking.remove(id)
        }
    }
}
