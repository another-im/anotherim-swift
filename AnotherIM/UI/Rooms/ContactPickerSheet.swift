import SwiftUI

/// Whom to invite (a group's Invite): Cancel and Invite in the sheet's bar, a find field under it and the picked
/// as capsules with their crosses; the account's contacts (none already in, nor ourselves) by name, each with the
/// round tick. A note over the list says what the picked will not see, when there is such.
struct ContactPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment

    let owner: BareJID
    let title: String
    var excluded: Set<String> = []
    var note: String?
    let onDone: ([String]) -> Void

    @State private var selected: Set<String> = []
    @State private var contacts: [RosterItem] = []
    @State private var query = ""
    @State private var isLoading = true

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .scrollDismissesKeyboard(.immediately)
            .kitBar(
                leading: { KitBarTextButton(title: String(localized: .globalCancel)) { dismiss() } },
                title: { KitBarTitle(title: title) },
                trailing: {
                    KitBarTextButton(title: String(localized: "Rooms.invite.send", defaultValue: "Invite"), isProminent: true, isEnabled: !selected.isEmpty) {
                        onDone(Array(selected).sorted())
                        dismiss()
                    }
                },
                strip: { strip }
            )
            .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if isLoading {
            ProgressView()
        } else if filtered.isEmpty {
            KitEmptyState(title: String(localized: "Rooms.contacts.none", defaultValue: "No contacts to pick"), systemImage: "person.2")
        } else {
            KitList {
                if let note {
                    KitSectionNote(text: note)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(filtered) { contact in
                    KitPickRow(
                        title: name(of: contact.jid),
                        isPicked: selected.contains(contact.jid),
                        onTap: { toggle(contact.jid) },
                        picture: {
                            if let jid = try? BareJID(contact.jid) {
                                KitAvatar(avatars: env.avatars, jid: jid, account: owner, size: .medium, name: name(of: contact.jid))
                            }
                        },
                        line: { Text(contact.jid) }
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in
                        SharedStyle.Space.x16 + SharedStyle.Fonts.element(SharedListRowIconSize.medium.size) + SharedStyle.Space.x12
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private var strip: some View {
        VStack(spacing: 0) {
            KitSearchField(prompt: String(localized: .globalSearch), text: $query)
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.vertical, SharedStyle.Space.x6)
            if !selected.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SharedStyle.Space.x6) {
                        ForEach(Array(selected).sorted(), id: \.self) { jid in
                            Button { selected.remove(jid) } label: {
                                HStack(spacing: SharedStyle.Space.x4) {
                                    Text(name(of: jid))
                                        .lineLimit(1)
                                    Image(systemName: "xmark")
                                        .font(SharedStyle.Fonts.caption.weight(.bold))
                                }
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                                .padding(SharedStyle.Label.pill)
                                .background(SharedStyle.Colors.Elements.active.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Chat.contactPicker.unpick", defaultValue: "Remove \(name(of: jid))"))
                        }
                    }
                    .padding(.horizontal, SharedStyle.Space.x16)
                    .padding(.bottom, SharedStyle.Space.x8)
                }
            }
        }
    }

    private var filtered: [RosterItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return contacts }
        return contacts.filter { $0.jid.lowercased().contains(needle) || $0.name.lowercased().contains(needle) }
    }

    private func toggle(_ jid: String) {
        if selected.contains(jid) { selected.remove(jid) } else { selected.insert(jid) }
    }

    private func load() async {
        defer { isLoading = false }
        guard let api = try? env.api() else { return }
        let roster = (try? await api.rosterGet(owner.rawValue)) ?? []
        contacts = roster
            .filter { !$0.jid.isEmpty && $0.jid.contains("@") && !excluded.contains($0.jid.lowercased()) && $0.jid.lowercased() != owner.rawValue }
            .sorted { Self.name(of: $0.jid, in: roster).localizedCaseInsensitiveCompare(Self.name(of: $1.jid, in: roster)) == .orderedAscending }
    }

    private func name(of jid: String) -> String {
        Self.name(of: jid, in: contacts)
    }

    private static func name(of jid: String, in list: [RosterItem]) -> String {
        if let item = list.first(where: { $0.jid == jid }), !item.name.isEmpty { return item.name }
        return jid.split(separator: "@").first.map(String.init) ?? jid
    }
}
