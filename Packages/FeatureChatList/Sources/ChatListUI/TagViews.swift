import AnotherComponents
import AnotherDesign
import AnotherModels
import ChatListCore
import SwiftUI

/// The user's tags: each opens its editor, a swipe removes it, and a new
/// one starts empty. The backend syncs them to the user's other devices.
struct TagsSheet: View {
    let model: ChatListModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.tags) { tag in
                    NavigationLink { TagEditor(model: model, tag: tag) } label: { Text(verbatim: tag.name) }
                        .swipeActions {
                            Button(role: .destructive) { Task { await model.remove(tag) } } label: { Text("Delete", bundle: .module) }
                                .tint(.negative)
                        }
                        .contextMenu {
                            Button(role: .destructive) { Task { await model.remove(tag) } } label: {
                                Label { Text("Delete", bundle: .module) } icon: { Image(systemName: "trash") }
                            }
                        }
                }
                NavigationLink { TagEditor(model: model, tag: ChatTag(name: "")) } label: {
                    Label { Text("New Tag", bundle: .module) } icon: { Image(systemName: "plus") }
                }
                .accessibilityIdentifier("tags.new")
            }
            .navigationTitle(Text("Tags", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    CloseButton(fallback: Text("Done", bundle: .module)) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 460)
        #endif
    }
}

/// A tag's name and what it shows: chosen chats, people or groups, only the
/// unread. Keys this editor does not show (accounts, a JID pattern, roster
/// groups, excluded chats) go back as they were.
private struct TagEditor: View {
    let model: ChatListModel
    @State private var tag: ChatTag
    @Environment(\.dismiss) private var dismiss

    init(model: ChatListModel, tag: ChatTag) {
        self.model = model
        _tag = State(initialValue: tag)
    }

    var body: some View {
        Form {
            Section {
                TextField(text: $tag.name) { Text("Name", bundle: .module) }
                    .accessibilityIdentifier("tags.name")
            }
            Section {
                Picker(selection: $tag.filter.kind) {
                    Text("People and Groups", bundle: .module).tag("")
                    Text("People", bundle: .module).tag("chat")
                    Text("Groups", bundle: .module).tag("muc")
                } label: {
                    Text("Show", bundle: .module)
                }
                Toggle(isOn: Binding(get: { tag.filter.unread == true }, set: { tag.filter.unread = $0 ? true : nil })) {
                    Text("Only Unread", bundle: .module)
                }
            }
            Section {
                ForEach(model.allChats) { chat in
                    let key = chat.id.jid.lowercased()
                    Toggle(isOn: Binding(get: { tag.filter.chats.contains(key) }, set: { on in
                        tag.filter.chats.removeAll { $0 == key }
                        if on { tag.filter.chats.append(key) }
                    })) {
                        Text(verbatim: chat.isSelf ? String(localized: "Saved messages", bundle: .module) : chat.title)
                    }
                }
            } header: {
                Text("Chats", bundle: .module)
            } footer: {
                Text("Chosen chats always show under the tag. With none chosen and nothing picked above, the tag shows every chat.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(tag.id.isEmpty ? Text("New Tag", bundle: .module) : Text(verbatim: tag.name))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    tag.name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await model.save(tag) }
                    dismiss()
                } label: { Text("Save", bundle: .module) }
                .disabled(tag.name.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("tags.save")
            }
        }
    }
}
