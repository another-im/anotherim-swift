import Foundation

enum ChatScreenLayout {
    private enum GroupPosition {
        case single
        case middle
        case first
        case last
    }

    private static let calendar = Calendar.autoupdatingCurrent

    static func buildItems(
        _ messages: [MessageSnapshot],
        pendingSends: [AttachmentSendPresentation]
    ) -> [ChatScreenItem] {
        var items = buildItems(messages)
        let messageIDs = Set(messages.map(\.localID))
        let pendingSends = pendingSends
            .filter { !messageIDs.contains($0.localID) }
            .sorted {
                $0.createdAt == $1.createdAt
                    ? $0.localID < $1.localID
                    : $0.createdAt < $1.createdAt
            }
        var previousTimestamp = messages.last?.timestamp

        for send in pendingSends {
            let timestamp = previousTimestamp.map { max($0, send.createdAt) } ?? send.createdAt
            if needsDaySeparator(previous: previousTimestamp, current: timestamp) {
                items.append(.daySeparator(makeDaySeparator(for: timestamp)))
            }
            items.append(.pendingAttachment(ChatPendingAttachmentItem(send: send)))
            previousTimestamp = timestamp
        }

        return items
    }

    static func buildItems(_ messages: [MessageSnapshot]) -> [ChatScreenItem] {
        guard !messages.isEmpty else { return [] }

        var items: [ChatScreenItem] = []
        items.reserveCapacity(messages.count * 2)

        for index in messages.indices {
            let current = messages[index]
            let previous = previousMessage(at: index, in: messages)
            let next = nextMessage(at: index, in: messages)

            if needsDaySeparator(previous: previous, current: current) {
                items.append(.daySeparator(makeDaySeparator(for: current)))
            }

            let groupPosition = makeGroupPosition(
                previous: previous,
                current: current,
                next: next,
                calendar: calendar
            )
            let isGroupChat = true // Demo mode until group chats are implemented.
            let isOwn = current.direction == .outbound

            items.append(.message(
                ChatMessageContainerItem(
                    message: current,
                    config: .init(
                        senderDisplayName: senderDisplayName(for: current),
                        showsSenderName: shouldShowSenderName(
                            isGroupChat: isGroupChat,
                            isOwn: isOwn,
                            groupPosition: groupPosition
                        ),
                        showsAvatar: shouldShowAvatar(
                            isGroupChat: isGroupChat,
                            isOwn: isOwn,
                            groupPosition: groupPosition
                        ),
                        reservesAvatarSpace: isGroupChat
                    )
                )
            ))
        }

        return items
    }

    static func latestVisibleInboundMessage(
        in items: [ChatScreenItem],
        from topID: ChatScreenItem.ID?,
        through bottomID: ChatScreenItem.ID?
    ) -> MessageSnapshot? {
        guard let topID, let bottomID else { return nil }
        guard let topIndex = items.firstIndex(where: { $0.id == topID }) else { return nil }
        guard let bottomIndex = items.lastIndex(where: { $0.id == bottomID }) else { return nil }

        let visibleRange = min(topIndex, bottomIndex) ... max(topIndex, bottomIndex)
        return items[visibleRange]
            .reversed()
            .compactMap(\.message)
            .first(where: { $0.direction == .inbound })
    }

    private static func previousMessage(
        at index: Int,
        in messages: [MessageSnapshot]
    ) -> MessageSnapshot? {
        guard index > messages.startIndex else { return nil }
        return messages[index - 1]
    }

    private static func nextMessage(
        at index: Int,
        in messages: [MessageSnapshot]
    ) -> MessageSnapshot? {
        guard index < messages.index(before: messages.endIndex) else { return nil }
        return messages[index + 1]
    }

    private static func needsDaySeparator(
        previous: MessageSnapshot?,
        current: MessageSnapshot
    ) -> Bool {
        guard let previous else { return true }
        return dayKey(for: previous.timestamp) != dayKey(for: current.timestamp)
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

    private static func makeDaySeparator(for message: MessageSnapshot) -> ChatDaySeparatorItem {
        makeDaySeparator(for: message.timestamp)
    }

    private static func dayKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 0
        let month = components.month ?? 0
        let day = components.day ?? 0
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func makeGroupPosition(
        previous: MessageSnapshot?,
        current: MessageSnapshot,
        next: MessageSnapshot?,
        calendar: Calendar
    ) -> GroupPosition {
        let joinsPrevious = canGroup(
            lhs: previous,
            rhs: current,
            calendar: calendar
        )
        let joinsNext = canGroup(
            lhs: current,
            rhs: next,
            calendar: calendar
        )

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

    private static func canGroup(
        lhs: MessageSnapshot?,
        rhs: MessageSnapshot?,
        calendar: Calendar
    ) -> Bool {
        guard let lhs, let rhs else { return false }
        guard senderKey(for: lhs) == senderKey(for: rhs) else { return false }
        return calendar.isDate(lhs.timestamp, inSameDayAs: rhs.timestamp)
    }

    private static func senderKey(for message: MessageSnapshot) -> String {
        let sender = message.fromJID.isEmpty
            ? "\(message.direction):\(message.dialogJID.rawValue)"
            : message.fromJID
        return String(sender.split(separator: "/", maxSplits: 1).first ?? Substring(sender))
    }

    private static func senderDisplayName(for message: MessageSnapshot) -> String {
        let sender = senderKey(for: message)
        return String(sender.split(separator: "@", maxSplits: 1).first ?? Substring(sender))
    }

    private static func shouldShowAvatar(
        isGroupChat: Bool,
        isOwn: Bool,
        groupPosition: GroupPosition
    ) -> Bool {
        guard isGroupChat, !isOwn else { return false }
        switch groupPosition {
        case .single, .last:
            return true

        case .first, .middle:
            return false
        }
    }

    private static func shouldShowSenderName(
        isGroupChat: Bool,
        isOwn: Bool,
        groupPosition: GroupPosition
    ) -> Bool {
        guard isGroupChat, !isOwn else { return false }
        switch groupPosition {
        case .single, .first:
            return true

        case .middle, .last:
            return false
        }
    }
}
