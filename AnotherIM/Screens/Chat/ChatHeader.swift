import SwiftUI

// MARK: - Line

/// The chat header's line under the name (anotherim-js views/chat-view.ts
/// `#header`, its `.under` box): who is typing, else what the chat is --
/// a contact's presence line (`PersonLine`), a room's subtitle
/// (`RoomPresentation.subtitle`), Blocked -- one line that the two take
/// turns in, the typing in the accent as Telegram has it. And the presence
/// dot that goes on the name line (chat-view.ts `presenceDot`, the user,
/// 2026-10-31: "moved upstairs, to the nick line"), which stays while the
/// contact types, as the web reads it for the dot then too.
struct ChatHeaderLine: Equatable {
    enum Style: Equatable {
        case plain
        case typing
        /// Blocked: the line in the negative colour.
        case alert
    }

    let text: String
    /// drawn where the whole does not fit; nil to cut it in the middle
    var shortText: String?
    let style: Style
    /// `PersonLine.tone` for the dot after the name; nil for none (a room, a blocked contact).
    let dotTone: String?
    /// The disappearing-messages timer in seconds, its mark before the words; 0 for none.
    var timer = 0
    /// a secret chat's lock before the name, green only while encrypted; nil in any other chat
    var secretLock: Bool?

    /// A 1:1 chat's (or the chat with ourselves): blocked, else typing, else the presence line.
    static func contact(presence: PersonLine, isTyping: Bool, isBlocked: Bool) -> ChatHeaderLine {
        if isBlocked {
            return ChatHeaderLine(text: String(localized: "Chat.status.blocked"), style: .alert, dotTone: nil)
        }
        let dot = presence.tone == "offline" || presence.tone.isEmpty ? nil : presence.tone
        if isTyping {
            return ChatHeaderLine(text: String(localized: .chatStatusComposing), style: .typing, dotTone: dot)
        }
        return ChatHeaderLine(text: presence.text, style: .plain, dotTone: dot)
    }

    /// a room's private message's: the room it came through (js `#pmLine`)
    static func privateMessage(room: String) -> ChatHeaderLine {
        ChatHeaderLine(text: String(localized: "Chat.privateMessage.line", defaultValue: "Private message in \(room)"), style: .plain, dotTone: nil)
    }

    static func secret(_ words: String) -> ChatHeaderLine {
        ChatHeaderLine(text: words, style: .plain, dotTone: nil)
    }

    /// A room's: its subtitle, which names the typists while anyone types
    /// (`RoomPresentation.subtitle`), in the accent then.
    static func room(subtitle: String, short: String, typists: [String]) -> ChatHeaderLine {
        ChatHeaderLine(text: subtitle, shortText: short == subtitle ? nil : short, style: typists.isEmpty ? .plain : .typing, dotTone: nil)
    }
}

// MARK: - Padlock

/// The header's padlock (anotherim-js chat-view.ts `#lockButton`): drawn
/// once the chat's encryption is known, closed while its messages are
/// encrypted, open -- in the warning -- when they are not; a 1:1's says
/// too when keys wait for review or the contact has no device to encrypt
/// to, as the line under the header does (`ChatSecurityState`).
enum ChatHeaderPadlock: Equatable {
    case encrypted
    case review
    case noDevices
    /// a group that was encrypted and can no longer be: nothing is sent (`OmemoRoomStatus.isHeld`)
    case held
    case off

    /// A 1:1's, from the line under the header; none while it loads, through a bridge or where OMEMO is not offered.
    init?(security: ChatSecurityState?) {
        switch security {
        case .encrypted: self = .encrypted
        case .review: self = .review
        case .noDevices: self = .noDevices
        case .disabled: self = .off
        case .bridged, .loading, nil: return nil
        }
    }

    /// A room's, from its switch (`ChatViewModel.encryptionSwitch`); none where the room cannot use OMEMO.
    init?(roomSwitch: Bool?, isHeld: Bool = false) {
        guard let roomSwitch else { return nil }
        self = isHeld ? .held : roomSwitch ? .encrypted : .off
    }

    var systemImage: String {
        switch self {
        case .encrypted: "lock.fill"
        case .review, .held: "lock.trianglebadge.exclamationmark"
        case .noDevices: "lock.slash"
        case .off: "lock.open"
        }
    }

    /// Nil for the bar's own colour: only what gives something up stands out.
    var tint: Color? {
        switch self {
        case .encrypted: nil
        case .review, .noDevices, .held: SharedStyle.Colors.Status.orange
        case .off: SharedStyle.Colors.Status.notEncrypted
        }
    }

    var label: String {
        switch self {
        case .encrypted: String(localized: .omemoPolicyEncrypted)
        case .review: String(localized: .omemoSyncKeysReview)
        case .noDevices: String(localized: .omemoSyncNoDevices)
        case .held: RoomPresentation.heldLine
        case .off: String(localized: .omemoPolicyDisabledThis)
        }
    }
}
