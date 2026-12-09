import SwiftUI

/// What every message row of one chat shares: who the chat is between, what a row may offer, and what its
/// controls do. Made by the screen; a row reads it when its cell is configured. A test or a preview takes the
/// defaults, which offer and do nothing.
@MainActor
struct ChatRowContext {
    let avatars: AvatarService
    let owner: BareJID
    let chat: BareJID
    var isGroupChat = false
    var authors: RoomAuthorsModel = .none
    var callBack: ChatCallBack = .none

    var canReply: (TackyMessage) -> Bool = { _ in false }
    var canReact: (TackyMessage) -> Bool = { _ in false }
    var canRetry: (TackyMessage) -> Bool = { _ in false }
    /// the quote's author line ("You" for our own)
    var replyAuthor: (TackyMessage) -> String = { _ in "" }
    /// the quoted row where the window holds it, for its thumbnail
    var replyTarget: (TackyMessage) -> TackyMessage? = { _ in nil }
    var reactorName: (String) -> String = { $0 }

    var onReply: (TackyMessage) -> Void = { _ in }
    var onOpenReply: (TackyMessage) -> Void = { _ in }
    var onReact: (String, TackyMessage) -> Void = { _, _ in }
    var onRetry: (TackyMessage) -> Void = { _ in }
    var onOpenAuthor: (TackyMessage) -> Void = { _ in }
    var onToggleSelection: (TackyMessage) -> Void = { _ in }
    /// the long press: the row and its bubble's frame in the window
    var onMenu: (ChatMessageContainerItem, CGRect) -> Void = { _, _ in }
    /// the menu's lines, for the system menu a right click opens on the mac
    var menuEntries: (ChatMessageContainerItem) -> [KitMenuEntry] = { _ in [] }
    var onAcceptInvite: (TackyMessage) -> Void = { _ in }
    var onDeclineInvite: (TackyMessage) -> Void = { _ in }
    var onJoinCall: (TackyMessage, Bool) -> Void = { _, _ in }
    var onDeclineCall: (TackyMessage) -> Void = { _ in }
}
