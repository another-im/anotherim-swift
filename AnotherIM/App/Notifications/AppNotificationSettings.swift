import another_xmpp
import Foundation

struct AppMessageNotificationKey: Hashable, Sendable {
    let owner: BareJID
    let messageId: String
}

struct AppNotificationDialogKey: Hashable, Sendable {
    let owner: BareJID
    let dialogId: BareJID
}

struct AppNotificationContactKey: Hashable, Sendable {
    let owner: BareJID
    let contact: BareJID
}

struct AppNotificationSettingsSnapshot: Sendable {
    var disabledAccounts: Set<BareJID> = []
    var mutedDialogs: Set<AppNotificationDialogKey> = []
    var mutedContacts: Set<AppNotificationContactKey> = []

    func isEnabled(owner: BareJID) -> Bool {
        !disabledAccounts.contains(owner)
    }

    func isEnabled(owner: BareJID, dialogId: BareJID) -> Bool {
        !mutedDialogs.contains(.init(owner: owner, dialogId: dialogId))
    }

    func isEnabled(owner: BareJID, contact: BareJID) -> Bool {
        !mutedContacts.contains(.init(owner: owner, contact: contact))
    }
}

struct AppNotificationFilter: Sendable {
    let settings: AppNotificationSettingsSnapshot

    func shouldShow(owner: BareJID, message: Message) -> Bool {
        guard message.direction == .incoming else { return false }
        guard message.retractedAt == nil else { return false }
        guard message.body?.isEmpty == false || message.attachment != nil else { return false }
        guard settings.isEnabled(owner: owner) else { return false }
        guard settings.isEnabled(owner: owner, dialogId: message.dialogId) else { return false }
        guard let sender = try? BareJID(message.senderId) else { return false }
        guard settings.isEnabled(owner: owner, contact: sender) else { return false }
        return true
    }
}
