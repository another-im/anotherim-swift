import Foundation

/// What may be done with one message in this chat, from the chat's standing: whether we can write here,
/// whether the contact is blocked, a room and our powers in it.
@MainActor
struct MessageCapabilities {
    let canSend: Bool
    let isBlocked: Bool
    let isGroupChat: Bool
    /// The chat's encryption is fixed (an OMEMO-only chat): no plaintext retry.
    let isEncryptionFixed: Bool
    let canModerateRoom: Bool?

    func canRetry(_ message: TackyMessage) -> Bool {
        message.isOutgoing && message.isFailed && !message.retracted && !isBlocked
    }

    func canReply(_ message: TackyMessage) -> Bool {
        canSend && message.isLiveWords
    }

    func canReact(_ message: TackyMessage) -> Bool {
        canSend && message.isLiveWords
    }

    /// Our own words, or the caption under our own file. A kind this app does not draw (a place, a poll)
    /// is no words to correct.
    func canEdit(_ message: TackyMessage) -> Bool {
        guard canSend, message.isOutgoing, message.isLiveWords else { return false }
        if message.isCaptioned { return true }
        guard message.content?.type == .text, message.attachments.isEmpty else { return false }
        return !message.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// In a room a retraction names the room's stanza-id, which our own row has only once the room's echo
    /// came back; before that libtacky refuses it.
    func canRetract(_ message: TackyMessage) -> Bool {
        !isBlocked && message.isOutgoing && message.isLiveWords && (!isGroupChat || !message.serverID.isEmpty)
    }

    /// Any row the backend gave an id, a call's and a tombstone's too.
    func canDeleteForMe(_ message: TackyMessage) -> Bool {
        !message.rowID.isEmpty
    }

    func canForward(_ message: TackyMessage) -> Bool {
        message.isLiveWords && (!message.body.isEmpty || !message.attachments.isEmpty)
    }

    func allowsPlaintextFallback(_ message: TackyMessage) -> Bool {
        message.isOutgoing && message.isFailed && message.encryption == "omemo" && message.failReason == "encrypt" && !isBlocked
            && !isEncryptionFixed
    }

    /// A room moderator may retract someone else's message (XEP-0425).
    func canModerate(_ message: TackyMessage) -> Bool {
        guard let canModerateRoom, !message.isOutgoing, message.isLiveWords else { return false }
        return canModerateRoom
    }
}
