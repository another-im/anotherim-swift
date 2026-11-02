import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ComposeCore
import SwiftUI

/// Where to send: chats and contacts, searched, ticked one or many; for
/// forwarding and for invitations. The chosen go out through `onDone` and
/// the sheet closes; Cancel closes it with nothing.
public struct RecipientPicker: View {
    @State private var model: RecipientPickerModel
    @Environment(\.dismiss) private var dismiss
    let title: Text
    let action: Text
    let source: (client: ComposeClient, account: String)?
    let onDone: ([ChatID]) -> Void

    /// Over a given list.
    public init(title: Text, action: Text, model: RecipientPickerModel, onDone: @escaping ([ChatID]) -> Void) {
        _model = State(initialValue: model)
        (self.title, self.action, self.source, self.onDone) = (title, action, nil, onDone)
    }

    /// Over the account's chats and contacts, as the client lists them.
    public init(title: Text, action: Text, client: ComposeClient, account: String, model: RecipientPickerModel, onDone: @escaping ([ChatID]) -> Void) {
        _model = State(initialValue: model)
        (self.title, self.action, self.source, self.onDone) = (title, action, (client, account), onDone)
    }

    public var body: some View {
        @Bindable var model = model
        NavigationStack {
            List(model.shown) { recipient in
                Button { model.toggle(recipient) } label: {
                    PeerRow(Text(verbatim: recipient.title), subtitle: Text(verbatim: recipient.id.jid), avatar: Avatar(name: recipient.title, jid: recipient.id.jid, shape: recipient.isRoom ? .room : .person)) {
                        SelectionMark(model.isSelected(recipient))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.isSelected(recipient) ? .isSelected : [])
                .accessibilityIdentifier("picker.\(recipient.id.jid)")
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
                    Button { dismiss() } label: { Text("Cancel", bundle: .module) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let chosen = model.selected
                        dismiss()
                        onDone(chosen)
                    } label: {
                        action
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
            PeerRow(
                Text(verbatim: request.nick.isEmpty ? request.jid : request.nick),
                subtitle: Text(verbatim: model.showsAccounts ? "\(request.jid) → \(request.account)" : request.jid),
                avatar: Avatar(name: request.nick.isEmpty ? request.jid : request.nick, jid: request.jid)
            ) {
                DecisionButtons(
                    onAccept: { Task { await model.answer(request, accept: true) } },
                    onDecline: { Task { await model.answer(request, accept: false) } }
                )
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpenChat(request.id) }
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
}

#Preview("Recipients") {
    RecipientPicker(title: Text(verbatim: "Forward"), action: Text(verbatim: "Send"), client: .fixture(), account: Fixtures.account, model: RecipientPickerModel()) { _ in }
}

#Preview("Requests") {
    NavigationStack {
        ContactRequestsView(model: ContactRequestsModel(client: .fixture())) { _ in }
    }
}
