import Foundation

/// Turns the window of history (oldest first) into the list's rows: a day
/// separator where the day changes, and a container per message with what
/// the bubble needs to know about its neighbours.
enum ChatScreenLayout {
    private enum GroupPosition {
        case single
        case middle
        case first
        case last
    }

    private static let calendar = Calendar.autoupdatingCurrent

    static func buildItems(
        _ messages: [TackyMessage],
        isGroupChat: Bool = false,
        highlightedTimestamp: Int64? = nil
    ) -> [ChatScreenItem] {
        guard !messages.isEmpty else { return [] }

        var items: [ChatScreenItem] = []
        items.reserveCapacity(messages.count * 2)

        for index in messages.indices {
            let current = messages[index]
            let previous = index > messages.startIndex ? messages[index - 1] : nil
            let next = index < messages.index(before: messages.endIndex) ? messages[index + 1] : nil

            if needsDaySeparator(previous: previous?.date, current: current.date) {
                items.append(.daySeparator(makeDaySeparator(for: current.date)))
            }

            // A day's unreadable run is a fact about the chat, not something
            // said: its own row, which no author's bubbles run through.
            if current.isUnreadableRun {
                items.append(.unreadableRun(ChatUnreadableRunItem(message: current)))
                continue
            }

            // So is a notice libtacky wrote (an OMEMO 0.3 session started).
            if current.isNotice {
                items.append(.notice(ChatNoticeItem(message: current)))
                continue
            }

            let groupPosition = makeGroupPosition(previous: previous, current: current, next: next, isGroupChat: isGroupChat)
            let isOwn = current.isOutgoing

            items.append(.message(
                ChatMessageContainerItem(
                    message: current,
                    config: .init(
                        senderDisplayName: senderDisplayName(for: current, isGroupChat: isGroupChat),
                        showsSenderName: shouldShowSenderName(isGroupChat: isGroupChat, isOwn: isOwn, groupPosition: groupPosition),
                        showsAvatar: shouldShowAvatar(isGroupChat: isGroupChat, isOwn: isOwn, groupPosition: groupPosition),
                        reservesAvatarSpace: isGroupChat,
                        isHighlighted: highlightedTimestamp == current.timestamp
                    )
                )
            ))
        }

        return items
    }

    /// Put a message into the ascending list by timestamp, replacing a row
    /// already there: a `New` and a page of history are two reports of the
    /// same row, and they race (history.ts `insert`).
    static func insert(_ message: TackyMessage, into messages: inout [TackyMessage]) -> Bool {
        if let at = messages.firstIndex(where: { $0.timestamp == message.timestamp }) {
            messages[at] = message
            return false
        }
        // Nearly always the newest, so scan from the end.
        var index = messages.endIndex
        while index > messages.startIndex, messages[index - 1].timestamp > message.timestamp {
            index -= 1
        }
        messages.insert(message, at: index)
        return true
    }

    private static func needsDaySeparator(previous: Date?, current: Date) -> Bool {
        guard let previous else { return true }
        return dayKey(for: previous) != dayKey(for: current)
    }

    private static func makeDaySeparator(for timestamp: Date) -> ChatDaySeparatorItem {
        ChatDaySeparatorItem(
            id: "chat-day-\(dayKey(for: timestamp))",
            timestamp: calendar.startOfDay(for: timestamp)
        )
    }

    private static func dayKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 0
        let month = components.month ?? 0
        let day = components.day ?? 0
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func makeGroupPosition(
        previous: TackyMessage?,
        current: TackyMessage,
        next: TackyMessage?,
        isGroupChat: Bool
    ) -> GroupPosition {
        let joinsPrevious = canGroup(lhs: previous, rhs: current, isGroupChat: isGroupChat)
        let joinsNext = canGroup(lhs: current, rhs: next, isGroupChat: isGroupChat)

        switch (joinsPrevious, joinsNext) {
        case (false, false):
            return .single

        case (false, true):
            return .first

        case (true, true):
            return .middle

        case (true, false):
            return .last
        }
    }

    private static func canGroup(lhs: TackyMessage?, rhs: TackyMessage?, isGroupChat: Bool) -> Bool {
        guard let lhs, let rhs, !lhs.isUnreadableRun, !rhs.isUnreadableRun, !lhs.isNotice, !rhs.isNotice else { return false }
        guard senderKey(for: lhs, isGroupChat: isGroupChat) == senderKey(for: rhs, isGroupChat: isGroupChat) else { return false }
        return calendar.isDate(lhs.date, inSameDayAs: rhs.date)
    }

    /// Who wrote a row, for running one author's rows together: the bare
    /// JID in a 1:1; in a room every author shares the room's bare JID, so
    /// the room's stable occupant id (XEP-0421, unmoved by a nick change),
    /// else the full `room/nick`.
    static func senderKey(for message: TackyMessage, isGroupChat: Bool) -> String {
        if message.isOutgoing { return "me" }
        let sender = message.fromJID.isEmpty ? message.jid : message.fromJID
        if isGroupChat {
            if !message.occupantID.isEmpty { return "id:\(message.occupantID)" }
            return sender.contains("/") ? sender : "nick:\(message.nick)"
        }
        return String(sender.split(separator: "/", maxSplits: 1).first ?? Substring(sender))
    }

    private static func senderDisplayName(for message: TackyMessage, isGroupChat: Bool) -> String {
        if !message.nick.isEmpty { return message.nick }
        let sender = message.fromJID.isEmpty ? message.jid : message.fromJID
        if isGroupChat, let nick = RoomAddress.nick(ofOccupant: sender) { return nick }
        let bare = String(sender.split(separator: "/", maxSplits: 1).first ?? Substring(sender))
        return String(bare.split(separator: "@", maxSplits: 1).first ?? Substring(bare))
    }

    private static func shouldShowAvatar(isGroupChat: Bool, isOwn: Bool, groupPosition: GroupPosition) -> Bool {
        guard isGroupChat, !isOwn else { return false }
        switch groupPosition {
        case .single, .last:
            return true

        case .first, .middle:
            return false
        }
    }

    private static func shouldShowSenderName(isGroupChat: Bool, isOwn: Bool, groupPosition: GroupPosition) -> Bool {
        guard isGroupChat, !isOwn else { return false }
        switch groupPosition {
        case .single, .first:
            return true

        case .middle, .last:
            return false
        }
    }
}
