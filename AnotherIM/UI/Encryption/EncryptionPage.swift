import SwiftfulRouting
import SwiftUI

/// Whose OMEMO keys a page shows: a contact's devices, or every member's
/// of a group.
enum EncryptionPageSubject {
    case contact(owner: BareJID, peer: BareJID)
    case room(RoomViewModel)
}

/// The keys page for `subject`, wherever it is opened.
struct EncryptionPage: View {
    let subject: EncryptionPageSubject
    let env: AppEnvironment

    var body: some View {
        switch subject {
        case let .contact(owner, peer):
            OMEMOKeysPage(env: env, owner: owner, peer: peer)

        case let .room(room):
            RoomEncryptionScreen(room: room)
        }
    }
}

/// How the keys open from where they were asked for (encryption-info.ts
/// `openEncryptionInfo`): always a modal of their own, never a page pushed
/// with Back.
enum EncryptionRoute: Equatable {
    /// A new modal over the window, or over the modal the opener is in:
    /// the wide window, where the contact's page stays in the info panel
    /// (or its dialog) underneath, as anotherim-js has it.
    case overWindow
    /// The opener's modal closed first, then the keys' opened in its
    /// place: a phone's sheets (the user, 2026-11-12: "a NEW modal that
    /// REPLACES the contact info modal").
    case replacingModal

    static func from(inModal: Bool, isWideWindow: Bool) -> EncryptionRoute {
        inModal && !isWideWindow ? .replacingModal : .overWindow
    }
}

extension AnyRouter {
    /// The OMEMO keys, the one way to them -- the contact's Encryption
    /// tile, a group's, the chat header's padlock, the security strip, a
    /// room's banner -- a modal of their own as `EncryptionRoute` says. A
    /// modal from a page in the wide window's info panel is the window's
    /// like any other: it sits over the panel, and closing it leaves the
    /// panel as it was.
    @MainActor
    func showEncryption(_ subject: EncryptionPageSubject, env: AppEnvironment, from modal: SharedModal?, isWideWindow: Bool) {
        let keys = { EncryptionPage(subject: subject, env: env) }
        switch EncryptionRoute.from(inModal: modal != nil, isWideWindow: isWideWindow) {
        case .overWindow:
            showModal(size: .keys, keys)

        case .replacingModal:
            leaveModal(modal) { router in
                router.showModal(size: .keys, keys)
            }
        }
    }
}

extension SharedModalSize {
    /// The OMEMO keys over a contact's page: a little wider than the page, so it reads as over it.
    static let keys = SharedModalSize(width: 520, height: 680)
}
