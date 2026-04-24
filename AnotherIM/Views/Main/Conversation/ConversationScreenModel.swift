import another_xmpp_swift
import Foundation
import SwiftUI

// MARK: - Model
@MainActor final class ConversationScreenModel: ObservableObject {
    @Published private(set) var items: [ConversationScreenItem] = []
    @Published private(set) var isLoadingOlder: Bool = false

    @Published private(set) var convStatus: String = ""
    @Published private(set) var participant: String = ""

    func rebuild(_ messages: [Message], _ isLoadingOlder: Bool) {
        items = ConversationScreenLayout.buildItems(messages)
        self.isLoadingOlder = isLoadingOlder
    }

    func updInfo(_ state: ConversationState) {
        participant = state.dialogId ?? L10n.Conversation.title
        convStatus = state.participantState.rawValue
    }

    func loadOlder() {
        guard !isLoadingOlder else {
            return
        }

        isLoadingOlder = true

        Task {
            await appStore.send(.conversation(.loadOlder))
        }
    }
}

// MARK: - Build
enum ConversationScreenLayout {
    private enum GroupPosition {
        case single
        case middle
        case first
        case last
    }

    private static let calendar = Calendar.autoupdatingCurrent

    static func buildItems(_ messages: [Message]) -> [ConversationScreenItem] {
        guard !messages.isEmpty else { return [] }

        var items: [ConversationScreenItem] = []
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

            let isGroupChat = true // TODO: for now (for testing) avatars always be visible, even 1-to-1 chats
            let isOwn = current.direction == .outbound

            items.append(.message(
                ConversationMessageContainerItem(
                    message: current,
                    config: .init(
                        senderDisplayName: current.senderId,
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

    private static func previousMessage(at index: Int, in messages: [Message]) -> Message? {
        guard index > messages.startIndex else { return nil }
        return messages[index - 1]
    }

    private static func nextMessage(at index: Int, in messages: [Message]) -> Message? {
        guard index < messages.index(before: messages.endIndex) else { return nil }
        return messages[index + 1]
    }

    private static func isEarlier(lhs: Message, rhs: Message) -> Bool {
        if lhs.dt != rhs.dt {
            return lhs.dt < rhs.dt
        }
        return lhs.id < rhs.id
    }

    private static func needsDaySeparator(previous: Message?, current: Message) -> Bool {
        guard let previous else { return true }
        return dayKey(for: previous.ts) != dayKey(for: current.ts)
    }

    private static func makeDaySeparator(for msg: Message) -> ConversationDaySeparatorItem {
        let dayKey = dayKey(for: msg.timestamp)
        return ConversationDaySeparatorItem(
            id: "day-\(dayKey)",
            ts: startOfDayTimestamp(for: msg.timestamp)
        )
    }

    private static func dayKey(for timestamp: Int64) -> String {
        let components = calendar.dateComponents(
            [.year, .month, .day],
            from: date(from: timestamp)
        )

        let year = components.year ?? 0
        let month = components.month ?? 0
        let day = components.day ?? 0

        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func startOfDayTimestamp(for timestamp: Int64) -> Int64 {
        let dayStart = calendar.startOfDay(for: date(from: timestamp))
        return Int64(dayStart.timeIntervalSince1970 * 1000)
    }

    private static func date(from timestamp: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
    }

    private static func makeGroupPosition(previous: Message?, current: Message, next: Message?, calendar: Calendar) -> GroupPosition {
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

    private static func canGroup(lhs: Message?, rhs: Message?, calendar: Calendar) -> Bool {
        guard let lhs, let rhs else { return false }
        guard lhs.senderId == rhs.senderId else { return false }
        return isSameDay(
            lhs: lhs.ts,
            rhs: rhs.ts,
            calendar: calendar
        )
    }

    private static func isSameDay(lhs: Int64, rhs: Int64, calendar: Calendar) -> Bool {
        calendar.isDate(
            date(from: lhs),
            inSameDayAs: date(from: rhs)
        )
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
