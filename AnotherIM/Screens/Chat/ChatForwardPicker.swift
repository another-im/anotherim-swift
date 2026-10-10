import SwiftUI

// MARK: - Forward picker
/// C7: the account's chats, Saved messages first, with a search; every
/// ticked chat gets one `message forward` in list order.
struct ChatForwardPicker: View {
    @Environment(\.dismiss) private var dismiss

    let owner: BareJID
    let loadTargets: @MainActor () async -> [ChatEntry]
    let onForward: ([String]) -> Void

    @State private var entries: [ChatEntry] = []
    @State private var selected: Set<String> = []
    @State private var query = ""
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if filtered.isEmpty {
                    ContentUnavailableView(String(localized: .chatsListSearchEmptyTitle), systemImage: "magnifyingglass")
                } else {
                    List(filtered) { entry in
                        Button {
                            if selected.contains(entry.jid) {
                                selected.remove(entry.jid)
                            } else {
                                selected.insert(entry.jid)
                            }
                        } label: {
                            HStack {
                                Text(name(of: entry))
                                    .foregroundStyle(SharedStyle.Colors.Text.main)
                                    .lineLimit(1)
                                Spacer()
                                if selected.contains(entry.jid) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                                } else {
                                    Image(systemName: "circle")
                                        .foregroundStyle(SharedStyle.Colors.Elements.inactive)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .searchable(text: $query)
            .navigationTitle(String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Chat.forward.send", defaultValue: "Send")) {
                        onForward(entries.map(\.jid).filter { selected.contains($0) })
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
        .task {
            entries = await loadTargets()
            isLoading = false
        }
    }

    private var filtered: [ChatEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter { name(of: $0).lowercased().contains(needle) || $0.jid.lowercased().contains(needle) }
    }

    private func name(of entry: ChatEntry) -> String {
        if entry.selfChat || entry.bareJID == owner.rawValue {
            return String(localized: .chatsListSelfNotes)
        }
        if !entry.name.isEmpty { return entry.name }
        return (try? BareJID(chat: entry.jid))?.localpart ?? entry.bareJID
    }
}
