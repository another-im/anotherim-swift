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
        highlightedTimestamp: Int64? = nil,
        firstUnread: Int64? = nil
    ) -> [ChatScreenItem] {
        guard !messages.isEmpty else { return [] }

        // The day of every row, one calendar question per day rather than
        // two per row: the rows are in order, so a row inside the day before
        // it needs none.
        let days = dayStarts(of: messages)
        var items: [ChatScreenItem] = []
        items.reserveCapacity(messages.count + 8)

        for index in messages.indices {
            if index == messages.startIndex || days[index] != days[index - 1] {
                items.append(.daySeparator(makeDaySeparator(dayStart: days[index])))
            }
            if messages[index].timestamp == firstUnread {
                items.append(.newMessages)
            }
            items.append(item(
                at: index,
                in: messages,
                sameDayAsPrevious: index > messages.startIndex && days[index - 1] == days[index],
                sameDayAsNext: index + 1 < messages.endIndex && days[index + 1] == days[index],
                isGroupChat: isGroupChat,
                highlightedTimestamp: highlightedTimestamp,
                firstUnread: firstUnread
            ))
        }

        return items
    }

    /// The row of `messages[index]` alone, as `buildItems` draws it: for a
    /// row patched in place (a status, a reaction, a retraction), whose
    /// neighbours and day are as they were.
    static func item(
        at index: Int,
        in messages: [TackyMessage],
        isGroupChat: Bool,
        highlightedTimestamp: Int64?,
        firstUnread: Int64? = nil
    ) -> ChatScreenItem {
        let date = messages[index].date
        return item(
            at: index,
            in: messages,
            sameDayAsPrevious: index > messages.startIndex && calendar.isDate(messages[index - 1].date, inSameDayAs: date),
            sameDayAsNext: index + 1 < messages.endIndex && calendar.isDate(messages[index + 1].date, inSameDayAs: date),
            isGroupChat: isGroupChat,
            highlightedTimestamp: highlightedTimestamp,
            firstUnread: firstUnread
        )
    }

    /// The rows for `messages.last`, just appended to the window, added to
    /// `items` (built from the window before it): the row before it is
    /// redrawn (its place in the author's run may change), a day separator
    /// goes in when the day turns. False, with `items` untouched, when
    /// `items` does not end with the row before it.
    static func appendLast(
        of messages: [TackyMessage],
        to items: inout [ChatScreenItem],
        isGroupChat: Bool,
        highlightedTimestamp: Int64?,
        firstUnread: Int64? = nil
    ) -> Bool {
        let index = messages.endIndex - 1
        guard index > messages.startIndex, items.last?.rowTimestamp == messages[index - 1].timestamp else { return false }
        items[items.endIndex - 1] = item(
            at: index - 1, in: messages, isGroupChat: isGroupChat, highlightedTimestamp: highlightedTimestamp, firstUnread: firstUnread
        )
        let date = messages[index].date
        if !calendar.isDate(messages[index - 1].date, inSameDayAs: date) {
            items.append(.daySeparator(makeDaySeparator(dayStart: calendar.startOfDay(for: date))))
        }
        items.append(item(
            at: index, in: messages, isGroupChat: isGroupChat, highlightedTimestamp: highlightedTimestamp, firstUnread: firstUnread
        ))
        return true
    }

    /// Whether the change from `old` to `new` leaves every other row as it
    /// was drawn: the same stamp, author and kind of row. Only then can a
    /// patched row be swapped in alone.
    static func drawsAlone(_ old: TackyMessage, _ new: TackyMessage, isGroupChat: Bool) -> Bool {
        old.timestamp == new.timestamp && old.isOutgoing == new.isOutgoing
            && old.isUnreadableRun == new.isUnreadableRun && old.isNotice == new.isNotice
            && old.nick == new.nick && old.fromJID == new.fromJID && old.jid == new.jid
            && senderKey(for: old, isGroupChat: isGroupChat) == senderKey(for: new, isGroupChat: isGroupChat)
            && ChatQuickResponses.offers(old, isRoom: isGroupChat) == ChatQuickResponses.offers(new, isRoom: isGroupChat)
    }

    private static func item(
        at index: Int,
        in messages: [TackyMessage],
        sameDayAsPrevious: Bool,
        sameDayAsNext: Bool,
        isGroupChat: Bool,
        highlightedTimestamp: Int64?,
        firstUnread: Int64?
    ) -> ChatScreenItem {
        let current = messages[index]

        // A day's unreadable run is a fact about the chat, not something
        // said: its own row, which no author's bubbles run through.
        if current.isUnreadableRun {
            return .unreadableRun(ChatUnreadableRunItem(message: current))
        }

        // So is a notice libtacky wrote (an OMEMO 0.3 session started).
        if current.isNotice {
            return .notice(ChatNoticeItem(message: current))
        }

        let previous = index > messages.startIndex ? messages[index - 1] : nil
        let next = index + 1 < messages.endIndex ? messages[index + 1] : nil
        // the new messages line stands between two rows, so no run goes through it
        let joinsPrevious = sameDayAsPrevious && current.timestamp != firstUnread
            && canGroup(lhs: previous, rhs: current, isGroupChat: isGroupChat)
        let joinsNext = sameDayAsNext && next?.timestamp != firstUnread
            && canGroup(lhs: current, rhs: next, isGroupChat: isGroupChat)
        let groupPosition = makeGroupPosition(joinsPrevious: joinsPrevious, joinsNext: joinsNext)
        let isOwn = current.isOutgoing

        return .message(
            ChatMessageContainerItem(
                message: current,
                config: .init(
                    senderDisplayName: senderDisplayName(for: current, isGroupChat: isGroupChat).withoutInvisibleControls,
                    showsSenderName: shouldShowSenderName(isGroupChat: isGroupChat, isOwn: isOwn, groupPosition: groupPosition),
                    showsAvatar: shouldShowAvatar(current, groupPosition: groupPosition),
                    reservesAvatarSpace: true,
                    isHighlighted: highlightedTimestamp == current.timestamp
                ),
                // buttons under a bubble stand between it and the author's next one
                joins: .init(
                    above: joinsPrevious && previous.map { ChatQuickResponses.offers($0, isRoom: isGroupChat) } != true,
                    below: joinsNext && !ChatQuickResponses.offers(current, isRoom: isGroupChat)
                )
            )
        )
    }

    /// What `insert` did.
    enum Upsert {
        /// A row new to the list, sorted in.
        case inserted
        /// The row of that stamp, replaced by a different report of it.
        case replaced
        /// The row of that stamp, already as reported.
        case unchanged
    }

    /// The first row past `readPoint` that libtacky counts as unread: someone
    /// else's, said and readable (chat-view.ts `countsUnread`).
    static func firstUnread(in messages: [TackyMessage], after readPoint: Int64) -> Int64? {
        messages.first { $0.timestamp > readPoint && countsUnread($0) }?.timestamp
    }

    private static func countsUnread(_ message: TackyMessage) -> Bool {
        !message.isOutgoing && !message.retracted && !message.isUnreadableRun && !message.isNotice
            && ["", "key_changed"].contains(message.unreadable) && message.content?.type != .call
    }

    /// Put a message into the ascending list by timestamp, replacing a row
    /// already there: a `New` and a page of history are two reports of the
    /// same row, and they race (history.ts `insert`). The stamp is the row's
    /// key within a chat (libtacky's `Message.timestamp`: "Microseconds, and
    /// also the row's key within a chat"; a row bumps a microsecond off a
    /// stamp already taken), so an equal stamp is the same row.
    @discardableResult
    static func insert(_ message: TackyMessage, into messages: inout [TackyMessage]) -> Upsert {
        // Nearly always the newest, so look at the end first.
        if let last = messages.last, last.timestamp < message.timestamp {
            messages.append(message)
            return .inserted
        }
        let at = lowerBound(message.timestamp, in: messages)
        if at < messages.endIndex, messages[at].timestamp == message.timestamp {
            guard messages[at] != message else { return .unchanged }
            messages[at] = message
            return .replaced
        }
        messages.insert(message, at: at)
        return .inserted
    }

    /// Where the row of `timestamp` is in the ascending list, if it is there.
    static func index(of timestamp: Int64, in messages: [TackyMessage]) -> Int? {
        let at = lowerBound(timestamp, in: messages)
        return at < messages.endIndex && messages[at].timestamp == timestamp ? at : nil
    }

    /// The first index whose stamp is not below `timestamp`.
    private static func lowerBound(_ timestamp: Int64, in messages: [TackyMessage]) -> Int {
        var low = messages.startIndex
        var high = messages.endIndex
        while low < high {
            let mid = (low + high) / 2
            if messages[mid].timestamp < timestamp {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func dayStarts(of messages: [TackyMessage]) -> [Date] {
        var starts: [Date] = []
        starts.reserveCapacity(messages.count)
        var day: DateInterval?
        for message in messages {
            let date = message.date
            if let current = day, current.start <= date, date < current.end {
                starts.append(current.start)
                continue
            }
            let interval = calendar.dateInterval(of: .day, for: date)
            day = interval
            starts.append(interval?.start ?? calendar.startOfDay(for: date))
        }
        return starts
    }

    private static func makeDaySeparator(dayStart: Date) -> ChatDaySeparatorItem {
        ChatDaySeparatorItem(
            id: "chat-day-\(dayKey(for: dayStart))",
            timestamp: dayStart
        )
    }

    private static func dayKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 0
        let month = components.month ?? 0
        let day = components.day ?? 0
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func makeGroupPosition(joinsPrevious: Bool, joinsNext: Bool) -> GroupPosition {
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

    /// Whether two rows of one day run together: one author, both said. A
    /// call's record and a group call's invite stand on their own and end
    /// the run before them, as a notice does (chat-view.ts `runEnd`).
    private static func canGroup(lhs: TackyMessage?, rhs: TackyMessage?, isGroupChat: Bool) -> Bool {
        guard let lhs, let rhs, !lhs.isUnreadableRun, !rhs.isUnreadableRun, !lhs.isNotice, !rhs.isNotice else { return false }
        guard !standsAlone(lhs), !standsAlone(rhs) else { return false }
        return senderKey(for: lhs, isGroupChat: isGroupChat) == senderKey(for: rhs, isGroupChat: isGroupChat)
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

    private static func standsAlone(_ message: TackyMessage) -> Bool {
        message.call != nil || message.callInvite != nil
    }

    /// The picture goes at the foot of a run of one sender's messages, in
    /// a 1:1 as in a room, ours (the account's, on our side) as theirs
    /// (chat-view.ts `showAvatar`); a call's record keeps the gutter empty
    /// (call-log-row.ts).
    private static func shouldShowAvatar(_ message: TackyMessage, groupPosition: GroupPosition) -> Bool {
        guard !standsAlone(message) else { return false }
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
