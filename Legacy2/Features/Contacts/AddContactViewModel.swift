import another_xmpp
import Foundation
import SwiftUI

@MainActor
final class AddContactViewModel: ObservableObject {
    @Published var contactText = ""
    @Published var selectedOwner: BareJID?
    @Published var errorText: String?
    @Published private(set) var isLoading = false

    let clientEntries: [(owner: BareJID, client: XMPPClientProto)]

    init(clientEntries: [(owner: BareJID, client: XMPPClientProto)]) {
        self.clientEntries = clientEntries
        selectedOwner = clientEntries.first?.owner
    }

    var isInputValid: Bool {
        selectedOwner != nil && parsedContact != nil && !isLoading
    }

    func save() async -> Bool {
        guard let owner = selectedOwner else {
            errorText = L10n.Contacts.Add.Error.noAccount
            return false
        }

        guard let contact = parsedContact else {
            errorText = L10n.Contacts.Add.Error.invalidJid
            return false
        }

        guard let client = clientEntries.first(where: { $0.owner == owner })?.client else {
            errorText = L10n.Contacts.Add.Error.noAccount
            return false
        }

        isLoading = true
        await client.dispatch(.roster(.setItem(jid: contact, name: nil, groups: [])))
        await client.dispatch(.presence(.subscribe(to: contact)))
        isLoading = false
        return true
    }

    private var parsedContact: BareJID? {
        let value = contactText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let jid = try? BareJID(value), jid.localpart != nil else {
            return nil
        }

        return jid
    }
}
