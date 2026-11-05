import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ComposeCore
import SwiftUI

/// Where to send: chats and contacts, searched, ticked one or many; for
/// forwarding and for invitations. The chosen go out through `onDone` and
/// the sheet closes; Cancel closes it with nothing. `note` stands over the
/// list (what an invitation cannot do, say).
public struct RecipientPicker: View {
    @State private var model: RecipientPickerModel
    @Environment(\.dismiss) private var dismiss
    let title: Text
    let action: Text
    let note: Text?
    let source: (client: ComposeClient, account: String)?
    let onDone: ([ChatID]) -> Void

    /// Over a given list.
    public init(title: Text, action: Text, note: Text? = nil, model: RecipientPickerModel, onDone: @escaping ([ChatID]) -> Void) {
        _model = State(initialValue: model)
        (self.title, self.action, self.note, self.source, self.onDone) = (title, action, note, nil, onDone)
    }

    /// Over the account's chats and contacts, as the client lists them.
    public init(
        title: Text, action: Text, note: Text? = nil, client: ComposeClient, account: String, model: RecipientPickerModel,
        onDone: @escaping ([ChatID]) -> Void
    ) {
        _model = State(initialValue: model)
        (self.title, self.action, self.note, self.source, self.onDone) = (title, action, note, (client, account), onDone)
    }

    public var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    ForEach(model.shown) { recipient in
                        Button { model.toggle(recipient) } label: {
                            PeerRow(Text(verbatim: recipient.title), subtitle: addressLine(recipient.id.jid, under: recipient.title), avatar: Avatar(name: recipient.title, jid: recipient.id.jid, shape: recipient.isRoom ? .room : .person)) {
                                SelectionMark(model.isSelected(recipient))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.isSelected(recipient) ? .isSelected : [])
                        .accessibilityIdentifier("picker.\(recipient.id.jid)")
                    }
                } header: {
                    note?.textCase(nil)
                }
            }
            .searchable(text: $model.query, prompt: Text("Name or address", bundle: .module))
            .overlay {
                if model.shown.isEmpty, !model.query.isEmpty { ContentUnavailableView.search(text: model.query) }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton(action) {
                        let chosen = model.selected
                        dismiss()
                        onDone(chosen)
                    }
                    .disabled(model.selected.isEmpty)
                    .accessibilityIdentifier("picker.done")
                }
            }
            .task {
                if let source { await model.load(from: source.client, account: source.account) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 480)
        #endif
    }
}

/// People asking to be contacts: Accept lets them see us and asks to see
/// them; Decline refuses. The asker's chat opens from the row.
public struct ContactRequestsView: View {
    let model: ContactRequestsModel
    let onOpenChat: (ChatID) -> Void

    public init(model: ContactRequestsModel, onOpenChat: @escaping (ChatID) -> Void) {
        (self.model, self.onOpenChat) = (model, onOpenChat)
    }

    public var body: some View {
        List(model.requests) { request in
            // The person opens their chat; the buttons under the name answer,
            // so a long address is not cut down to make room for them.
            VStack(alignment: .leading, spacing: Space.small) {
                Button { onOpenChat(request.id) } label: {
                    PeerRow(Text(verbatim: request.nick.isEmpty ? request.jid : request.nick), subtitle: subtitle(request), avatar: Avatar(name: request.nick.isEmpty ? request.jid : request.nick, jid: request.jid))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                DecisionButtons(
                    onAccept: { Task { await model.answer(request, accept: true) } },
                    onDecline: { Task { await model.answer(request, accept: false) } }
                )
                .padding(.leading, AvatarSize.list + Space.medium)
            }
            // A container: on a bare stack the id would be every child's, its buttons' too.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("requests.\(request.jid)")
        }
        .overlay {
            if model.requests.isEmpty {
                ContentUnavailableView { Label { Text("No requests", bundle: .module) } icon: { Image(systemName: "person.crop.circle.badge.checkmark") } }
            }
        }
        .navigationTitle(Text("Contact Requests", bundle: .module))
        .task { await model.watch() }
    }

    /// The address under a nick (the title is the address when there is none), and whose request it is with more than one account.
    private func subtitle(_ request: ContactRequest) -> Text? {
        let address = request.nick.isEmpty ? nil : request.jid
        let account = model.showsAccounts ? "→ \(request.account)" : nil
        let line = [address, account].compactMap(\.self).joined(separator: " ")
        return line.isEmpty ? nil : Text(verbatim: line)
    }
}

#Preview("Recipients") {
    RecipientPicker(title: Text(verbatim: "Forward"), action: Text(verbatim: "Send"), client: .fixture(), account: Fixtures.account, model: RecipientPickerModel()) { _ in }
}

#Preview("Requests") {
    NavigationStack {
        ContactRequestsView(model: ContactRequestsModel(client: .fixture())) { _ in }
    }
}
