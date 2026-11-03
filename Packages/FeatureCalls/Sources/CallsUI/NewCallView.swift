import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import CallsCore
import SwiftUI

/// New Call, as WhatsApp's: every enabled account's contacts by letter with
/// an index, searched by name or address; each row calls with sound or with
/// video, and the sheet closes for the call screen. `canCall` false while a
/// call is under way.
public struct NewCallView: View {
    @State private var model: NewCallModel
    let canCall: Bool
    @Environment(\.dismiss) private var dismiss

    public init(model: NewCallModel, canCall: Bool = true) {
        _model = State(initialValue: model)
        self.canCall = canCall
    }

    public var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                ForEach(model.sections) { section in
                    Section {
                        ForEach(section.items) { contact in
                            row(contact)
                        }
                    } header: {
                        Text(verbatim: section.letter)
                    }
                    .sectionIndex(section.letter)
                }
            }
            .sectionIndexShown()
            #if os(iOS)
            .listStyle(.plain)
            #endif
            .overlay { emptyState }
            .searchable(text: $model.query, prompt: Text("Name or address", bundle: .module))
            .navigationTitle(Text("New Call", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                        .accessibilityIdentifier("newcall.close")
                }
            }
            .task { await model.load() }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private func row(_ contact: ContactHit) -> some View {
        let name = contact.shownName
        let subtitle = model.showsAccounts ? Text(verbatim: contact.id.account) : addressLine(contact.id.jid, under: name)
        return PeerRow(Text(verbatim: name), subtitle: subtitle, avatar: Avatar(name: name, jid: contact.id.jid, account: contact.id.account)) {
            HStack(spacing: Space.tight) {
                callButton(contact, video: false)
                callButton(contact, video: true)
            }
        }
    }

    private func callButton(_ contact: ContactHit, video: Bool) -> some View {
        Button {
            dismiss()
            model.call(contact, video: video)
        } label: {
            Image(systemName: video ? "video" : "phone")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .tint(.accent)
        .disabled(!canCall)
        .accessibilityLabel(video ? Text("Video call", bundle: .module) : Text("Audio call", bundle: .module))
        .accessibilityIdentifier("newcall.\(video ? "video" : "audio").\(contact.id.jid)")
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.isLoaded {
            ProgressView()
        } else if model.sections.isEmpty {
            if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView {
                    Label { Text("No contacts yet", bundle: .module) } icon: { Image(systemName: "person.2") }
                } description: {
                    Text("Add a contact in New Chat to call them.", bundle: .module)
                }
            } else {
                ContentUnavailableView.search(text: model.query)
            }
        }
    }
}

#Preview("New call") {
    NewCallView(model: NewCallModel(client: .fixture()))
}
