import Foundation
import Observation

// MARK: - Item
/// One row of the chat's list: a message (a `TackyMessage` keyed by its
/// microsecond stamp), a day's run of OMEMO messages this device could not
/// read, a notice libtacky wrote into the chat, a day separator, the line
/// over what was unread when the chat was opened, or the line over the top
/// when what is older is only messages this device cannot read.
enum ChatScreenItem: Identifiable, Equatable, Sendable {
    case message(ChatMessageContainerItem)
    case unreadableRun(ChatUnreadableRunItem)
    case notice(ChatNoticeItem)
    case daySeparator(ChatDaySeparatorItem)
    case newMessages
    case unreadableAbove

    static let newMessagesID = "new-messages"
    static let unreadableAboveID = "unreadable-above"

    var id: String {
        switch self {
        case .message(let container):
            return ChatScreenItem.messageID(container.message.timestamp)

        case .unreadableRun(let run):
            return ChatScreenItem.messageID(run.message.timestamp)

        case .notice(let notice):
            return ChatScreenItem.messageID(notice.message.timestamp)

        case .daySeparator(let separator):
            return separator.id

        case .newMessages:
            return ChatScreenItem.newMessagesID

        case .unreadableAbove:
            return ChatScreenItem.unreadableAboveID
        }
    }

    var message: TackyMessage? {
        guard case .message(let container) = self else { return nil }
        return container.message
    }

    /// The stamp of the message a row draws; `nil` for a day separator.
    var rowTimestamp: Int64? {
        switch self {
        case .message(let container): return container.message.timestamp
        case .unreadableRun(let run): return run.message.timestamp
        case .notice(let notice): return notice.message.timestamp
        case .daySeparator, .newMessages, .unreadableAbove: return nil
        }
    }

    /// The list id of a message row, for scroll commands.
    static func messageID(_ timestamp: Int64) -> String {
        "m:\(timestamp)"
    }
}

extension ChatScreenItem: ScrollEngineRow {
    /// Rows of a kind are about one height until measured: a day separator
    /// is always the same, a message is as tall as the ones before it.
    var estimateClass: Int {
        switch self {
        case .message: return 0
        case .daySeparator: return 1
        case .notice: return 2
        case .unreadableRun: return 3
        case .newMessages: return 4
        case .unreadableAbove: return 5
        }
    }

    var isPassedOver: Bool {
        switch self {
        case .daySeparator, .newMessages, .unreadableAbove: return true
        case .message, .unreadableRun, .notice: return false
        }
    }
}

// MARK: - Message container
struct ChatMessageContainerItem: Equatable, Sendable {
    struct Config: Equatable, Sendable {
        let senderDisplayName: String
        let showsSenderName: Bool
        let showsAvatar: Bool
        let reservesAvatarSpace: Bool
        /// The row a jump landed on, tinted until the fade.
        let isHighlighted: Bool
        /// Pinned for this account (`ChatRowMarks`, ChatPins.swift).
        var isPinned = false
        /// read again on this visit after a correction: washed until the chat is left (`ChatRowMarks`)
        var staysEdited = false
        /// The check circle of selection mode (`ChatRowMarks`, ChatSelection.swift).
        var selection: ChatRowSelection = .off
        /// Who read this row of ours, in a room or a 1:1 chat: its read
        /// pair's words and its menu's views (`ChatRowMarks`, ChatReaders.swift).
        var readBy: ChatReadBy = .none
        /// A room member's `@nick` in the words that came with no mention of its own.
        var nickMentions: [TackyTypes.Mention] = []
        /// Where the chat's search matched this row's words (`ChatRowMarks`, ChatSearch.swift).
        var searchMatches: [Range<Int>] = []
        /// Its sender is hidden in the room: drawn folded (`ChatHiddenSenders`).
        var isHidden = false
        /// Refused because we blocked them, and they still are: Unblock in Retry's place (`ChatRowMarks`).
        var isRefusedByBlock = false
        /// Refused because the group could not be encrypted, and it still cannot, as far as is known (`ChatRowMarks`).
        var isRefusedByOpenRoom = false
        /// the same in a lobby that waits for the user's word: nothing goes in the clear before it
        var isHeldByLobby = false
        /// Of a row too long for the server: a change brings or takes its buttons (`ChatRowMarks`).
        var longRules = ChatLongRules()
        /// Of a row with buttons under it: whether its replies are live, what was pressed (`ChatRowMarks`).
        var quick = ChatQuickMark()
    }

    let message: TackyMessage
    let config: Config
    /// Only `below` is compared, the room under the bubble being by it. `above` changes no height, so an older page's
    /// row of the same author arriving above is no change of the row for the list; the corners are drawn through
    /// `ChatBubbleJoins`.
    var joins = ChatBubbleJoin.Value()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.config == rhs.config && lhs.joins.below == rhs.joins.below
    }
}

/// What the chat lets our words too long for the server do.
struct ChatLongRules: Equatable, Sendable {
    var canWrite = true
    /// words that were encrypted would be again
    var canSeal = true
    var canAttach = true
    /// `asTextFileID` of those too long even in parts
    var unsplittable: Set<String> = []
}

// MARK: - Bubble joins
/// Whether the author's bubble above and below runs into a row's: its corners on the author's side drawn joined.
/// One per row, read by the row's bubble alone, so a change redraws that bubble and nothing else, with no
/// reconfigure and no measuring by the list.
@MainActor @Observable final class ChatBubbleJoin {
    struct Value: Equatable, Sendable {
        var above = false
        var below = false
    }

    var value = Value()

    /// for a row drawn outside a chat's list
    static let none = ChatBubbleJoin()
}

/// Each row's joins by its id, set from the rows as they are built.
@MainActor final class ChatBubbleJoins {
    private var joins: [ChatScreenItem.ID: ChatBubbleJoin] = [:]

    func join(for id: ChatScreenItem.ID) -> ChatBubbleJoin {
        if let join = joins[id] { return join }
        let join = ChatBubbleJoin()
        joins[id] = join
        return join
    }

    func set(items: [ChatScreenItem]) {
        var kept: [ChatScreenItem.ID: ChatBubbleJoin] = [:]
        kept.reserveCapacity(items.count)
        for case .message(let container) in items {
            let id = ChatScreenItem.messageID(container.message.timestamp)
            let join = joins[id] ?? ChatBubbleJoin()
            if join.value != container.joins { join.value = container.joins }
            kept[id] = join
        }
        joins = kept
    }
}

// MARK: - Unreadable run
/// libtacky's run row (`unreadable: run`, content `unreadable`): the OMEMO
/// messages of one chat and day that this device could not read, counted
/// instead of stored one by one.
struct ChatUnreadableRunItem: Equatable, Sendable {
    let message: TackyMessage

    /// How many messages of the day could not be read here.
    var count: Int { message.content?.count ?? 0 }
    /// How many of `count` were encrypted for this device and would not decrypt.
    var crypto: Int { message.content?.crypto ?? 0 }
}

// MARK: - Notice
/// A notice libtacky wrote into the chat, a fact about it rather than
/// something said: `omemo_session` (libtacky 1.0.0-beta4), an OMEMO 0.3
/// session started with a device where OMEMO 2 was possible; since
/// libtacky 1.2.23 a contact request and its answer (`subscription_*`);
/// since 1.3.0 a members-only room's change in who belongs
/// (`muc_membership`); and any notice of a kind this app does not know
/// (`TackyMessage.isUnknownNotice`), in libtacky's words.
struct ChatNoticeItem: Equatable, Sendable {
    let message: TackyMessage

    /// The line: a membership change in the app's words, naming the person
    /// as libtacky does (`TackyMembership.person`); any other notice
    /// libtacky's own line, in English.
    var text: String {
        text(peerName: "")
    }

    /// The same, a line that names the other side naming them: in a room
    /// by the nick, else as the chat's `peerName` (the contact).
    func text(peerName: String) -> String {
        if let membership = message.membership, let line = Self.membershipLine(membership) {
            return line
        }
        if message.content?.wireType == "ephemeral_timer", let line = timerLine(peerName: peerName) {
            return line
        }
        if message.content?.wireType == ChatPinsModel.lineType {
            return pinLine(peerName: peerName)
        }
        return message.content?.body ?? ""
    }

    /// A chat's disappearing-messages timer set or turned off (anotherim-js `serviceText`).
    private func timerLine(peerName: String) -> String? {
        let content = message.raw["content"]
        let seconds = max(0, Int(content["seconds"].stringValue) ?? content["seconds"].intValue)
        let by = content["by"].stringValue
        let own = content["own"].boolValue || by == "me" || (by.isEmpty && message.isOutgoing)
        let time = DisappearingWords.label(seconds)
        if own {
            return seconds == 0
                ? String(localized: "Chat.notice.timer.offOwn", defaultValue: "You turned off disappearing messages")
                : String(localized: "Chat.notice.timer.setOwn", defaultValue: "You set messages to disappear after \(time)")
        }
        let name = RoomAddress.nick(ofOccupant: by) ?? peerName
        guard !name.isEmpty else { return nil }
        return seconds == 0
            ? String(localized: "Chat.notice.timer.off", defaultValue: "\(name) turned off disappearing messages")
            : String(localized: "Chat.notice.timer.set", defaultValue: "\(name) set messages to disappear after \(time)")
    }

    /// A pin for both or for everyone (anotherim-js `serviceText`, kind `pin`):
    /// who pinned what, the message's first line.
    private func pinLine(peerName: String) -> String {
        let content = message.raw["content"]
        let what = content["body"].stringValue.split(separator: "\n", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if content["own"].boolValue {
            return what.isEmpty
                ? String(localized: "Chat.notice.pin.own", defaultValue: "You pinned a message")
                : String(localized: "Chat.notice.pin.ownWhat", defaultValue: "You pinned “\(what)”")
        }
        let by = content["by"].stringValue
        let name = by.contains("@") ? (peerName.isEmpty ? by : peerName) : by
        return what.isEmpty
            ? String(localized: "Chat.notice.pin", defaultValue: "\(name) pinned a message")
            : String(localized: "Chat.notice.pin.what", defaultValue: "\(name) pinned “\(what)”")
    }

    /// A membership change on one line (anotherim-js `membershipText`, one
    /// person a row); nil for a kind a later libtacky adds, whose row's body
    /// says it instead, never a bare name.
    static func membershipLine(_ membership: TackyMembership) -> String? {
        let name = membership.person
        guard !name.isEmpty else { return nil }
        switch membership.kind {
        case "joined":
            return String(localized: "Chat.notice.membership.joined", defaultValue: "\(name) joined")

        case "left":
            return String(localized: "Chat.notice.membership.left", defaultValue: "\(name) left")

        case "removed":
            return String(localized: "Chat.notice.membership.removed", defaultValue: "\(name) was removed")

        case "banned":
            return String(localized: "Chat.notice.membership.banned", defaultValue: "\(name) was banned")

        case "renamed" where !membership.newNick.isEmpty:
            let newNick = membership.newNick
            return String(localized: "Chat.notice.membership.renamed", defaultValue: "\(name) is now \(newNick)")

        default:
            return nil
        }
    }
}

// MARK: - Day separator
struct ChatDaySeparatorItem: Identifiable, Equatable, Sendable {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.doesRelativeDateFormatting = true
        formatter.locale = .current
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter
    }()

    let id: String
    let timestamp: Date

    var title: String {
        if Calendar.current.isDateInToday(timestamp) {
            return String(localized: .chatDateToday)
        }
        if Calendar.current.isDateInYesterday(timestamp) {
            return String(localized: .chatDateYesterday)
        }
        return ChatDaySeparatorItem.formatter.string(from: timestamp)
    }
}
