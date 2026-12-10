import SwiftUI
import UIKit

/// An invite link to a room with channels: how long it lives, how many uses, where it leads, whether it makes
/// admins and a label; the link just made with Share and Copy; the links made before, each with Revoke.
struct Muc2InviteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject var model: Muc2InviteFormModel
    @State private var didCopy = false

    var body: some View {
        KitForm {
            if let made = model.made, let link = made.uri, !link.isEmpty {
                madeSection(made, link: link)
            }
            formSection
            if let error = model.error, !error.isEmpty {
                Section { KitFormError(text: error) }
            }
            linksSection
        }
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Muc2.invite.title", defaultValue: "Invite link"), close: { dismiss() })
        .task { await model.loadLinks() }
    }

    private func madeSection(_ made: TackyTypes.MuxInvite, link: String) -> some View {
        KitSection(
            title: String(localized: "Muc2.invite.link", defaultValue: "Link"),
            note: (made.expire ?? 0) > 0
                ? String(localized: "Muc2.invite.expires", defaultValue: "Expires \(dateFromMicroseconds(made.expire ?? 0).formatted(date: .abbreviated, time: .shortened))")
                : nil
        ) {
            Text(link)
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
                UIPasteboard.general.setPrivateString(link)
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
        KitSection(title: String(localized: "Muc2.invite.new", defaultValue: "New link")) {
            Picker(String(localized: "Muc2.invite.expiry", defaultValue: "Expires after"), selection: $model.expire) {
                ForEach(model.expiryChoices, id: \.self) { seconds in
                    Text(model.expiryTitle(seconds)).tag(seconds)
                }
            }
            Picker(String(localized: "Muc2.invite.uses", defaultValue: "Uses"), selection: $model.uses) {
                ForEach(model.useChoices, id: \.self) { count in
                    Text(count == 0 ? String(localized: "Muc2.invite.noLimit", defaultValue: "No limit") : String(count)).tag(count)
                }
            }
            if !model.channels.isEmpty {
                Picker(String(localized: "Muc2.invite.leadsTo", defaultValue: "Leads to"), selection: $model.channel) {
                    Text(String(localized: "Muc2.invite.wholeRoom", defaultValue: "The whole room")).tag("")
                    ForEach(model.channels, id: \.jid) { channel in
                        Text(Muc2ChannelRow.title(channel)).tag(channel.jid)
                    }
                }
            }
            if model.mayMakeAdmins {
                KitToggleRow(title: String(localized: "Muc2.invite.admin", defaultValue: "Joins as an admin"), isOn: $model.admin)
            }
            TextField(String(localized: "Muc2.invite.label", defaultValue: "Label (optional)"), text: $model.label)
                .font(SharedStyle.Fonts.body)
            Button {
                didCopy = false
                Task {
                    await model.make()
                    await model.loadLinks()
                }
            } label: {
                HStack {
                    Label(String(localized: "Muc2.invite.make", defaultValue: "Create link"), systemImage: "link")
                        .font(SharedStyle.Fonts.body)
                    Spacer()
                    if model.busy { ProgressView() }
                }
            }
            .disabled(model.busy)
        }
    }

    @ViewBuilder private var linksSection: some View {
        KitSection(title: String(localized: "Muc2.invite.active", defaultValue: "Active links")) {
            if let links = model.links {
                if links.isEmpty {
                    Text(String(localized: "Muc2.invite.none", defaultValue: "No active links"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                ForEach(links, id: \.id) { link in
                    Muc2InviteLinkRow(link: link, isRevoking: model.revoking.contains(link.id ?? "")) {
                        Task { await model.revoke(link.id ?? "") }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// A link made before: its label or what it grants, how much of it is used and until when, and Revoke.
struct Muc2InviteLinkRow: View {
    let link: TackyTypes.MuxInvite
    let isRevoking: Bool
    let onRevoke: () -> Void

    private var title: String {
        if let label = link.label, !label.isEmpty { return label }
        return link.grant == "admin"
            ? String(localized: "Muc2.invite.row.admin", defaultValue: "Admin link")
            : String(localized: "Muc2.invite.row.member", defaultValue: "Member link")
    }

    var body: some View {
        KitRow(title: title, subtitle: Muc2InviteFormModel.usage(link), leading: { EmptyView() }, trailing: {
            if isRevoking {
                ProgressView()
            } else {
                Button(String(localized: "Muc2.invite.revoke", defaultValue: "Revoke"), action: onRevoke)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                    .buttonStyle(.plain)
                    .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
            }
        })
        .accessibilityElement(children: .contain)
    }
}
