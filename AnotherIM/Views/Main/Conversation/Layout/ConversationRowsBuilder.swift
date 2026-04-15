import another_xmpp_swift
import Foundation

public struct ConversationRowsBuilder: Sendable {
    public struct Configuration: Sendable {
        public var showsAvatarsInDirectChat: Bool
        public var showsSenderNamesInGroupChat: Bool
        public var calendar: Calendar

        public init(
            showsAvatarsInDirectChat: Bool = false,
            showsSenderNamesInGroupChat: Bool = true,
            calendar: Calendar = .current
        ) {
            self.showsAvatarsInDirectChat = showsAvatarsInDirectChat
            self.showsSenderNamesInGroupChat = showsSenderNamesInGroupChat
            self.calendar = calendar
        }
    }

    private let configuration: Configuration

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    public func buildRows(messages: [Message], isGroupChat: Bool) -> [ConversationRowPlan] {
        let sortedMessages = messages.sorted { lhs, rhs in
            lhs.anchor < rhs.anchor
        }

        var rows: [ConversationRowPlan] = []
        var previousDayStart: Date?

        for index in sortedMessages.indices {
            let message = sortedMessages[index]
            let dayStart = configuration.calendar.startOfDay(for: message.date)

            if previousDayStart != dayStart {
                rows.append(.daySeparator(makeDaySeparatorRow(for: dayStart)))
                previousDayStart = dayStart
            }

            let previousMessage = index > 0 ? sortedMessages[index - 1] : nil
            let nextMessage = index + 1 < sortedMessages.count ? sortedMessages[index + 1] : nil

            rows.append(
                .message(
                    makeMessageRow(
                        message: message,
                        previousMessage: previousMessage,
                        nextMessage: nextMessage,
                        isGroupChat: isGroupChat
                    )
                )
            )
        }

        return rows
    }

    private func makeDaySeparatorRow(for dayStart: Date) -> DaySeparatorRowPlan {
        DaySeparatorRowPlan(
            id: "day:\(Int64(dayStart.timeIntervalSince1970))",
            date: dayStart,
            title: Self.dayFormatter.string(from: dayStart)
        )
    }

    private func makeMessageRow(message: Message, previousMessage: Message?, nextMessage: Message?, isGroupChat: Bool) -> MessageRowPlan {
        let alignment: MessageRowAlignment = message.direction == .inbound ? .leading : .trailing
        let isFirstInGroup = !belongsToSameVisualGroup(previousMessage, message)
        let isLastInGroup = !belongsToSameVisualGroup(message, nextMessage)

        let groupPosition: MessageGroupPosition
        switch (isFirstInGroup, isLastInGroup) {
        case (true, true):
            groupPosition = .single

        case (true, false):
            groupPosition = .first

        case (false, false):
            groupPosition = .middle

        case (false, true):
            groupPosition = .last
        }

        let isFirstInSection = previousMessage == nil || !isSameDay(previousMessage, message)
        let isLastInSection = nextMessage == nil || !isSameDay(message, nextMessage)

        let sectionPosition: MessageSectionPosition
        switch (isFirstInSection, isLastInSection) {
        case (true, true):
            sectionPosition = .single

        case (true, false):
            sectionPosition = .first

        case (false, false):
            sectionPosition = .middle

        case (false, true):
            sectionPosition = .last
        }

        let showsAvatar = shouldShowAvatar(
            message: message,
            isGroupChat: isGroupChat,
            isLastInGroup: isLastInGroup
        )
        let showsSenderName = shouldShowSenderName(
            message: message,
            isGroupChat: isGroupChat,
            isFirstInGroup: isFirstInGroup
        )

        return MessageRowPlan(
            id: "msg:\(message.id)",
            messageAnchor: message.anchor,
            alignment: alignment,
            groupPosition: groupPosition,
            sectionPosition: sectionPosition,
            showsAvatar: showsAvatar,
            showsSenderName: showsSenderName
        )
    }

    private func belongsToSameVisualGroup(_ lhs: Message?, _ rhs: Message?) -> Bool {
        guard let lhs, let rhs else { return false }
        guard isSameDay(lhs, rhs) else { return false }
        return lhs.senderId == rhs.senderId
            && lhs.direction == rhs.direction
    }

    private func isSameDay(_ lhs: Message?, _ rhs: Message?) -> Bool {
        guard let lhs, let rhs else { return false }
        return configuration.calendar.isDate(lhs.date, inSameDayAs: rhs.date)
    }

    private func shouldShowAvatar(message: Message, isGroupChat: Bool, isLastInGroup: Bool) -> Bool {
        guard message.direction == .inbound else { return false }
        guard isLastInGroup else { return false }
        if isGroupChat { return true }
        return configuration.showsAvatarsInDirectChat
    }

    private func shouldShowSenderName(message: Message, isGroupChat: Bool, isFirstInGroup: Bool) -> Bool {
        guard isGroupChat else { return false }
        guard configuration.showsSenderNamesInGroupChat else { return false }
        guard message.direction == .inbound else { return false }
        return isFirstInGroup
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}
