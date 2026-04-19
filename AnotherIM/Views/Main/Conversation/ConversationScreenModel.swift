import another_xmpp_swift
import Foundation
import SwiftUI

// MARK: - Model
@MainActor final class ConversationScreenModel: ObservableObject {
    @Published private(set) var items: [ConversationScreenItem] = []
    @Published private(set) var isLoadingOlder: Bool = false

    func rebuild(_ messages: [Message], _ isLoadingOlder: Bool) {
        items = ConversationScreenLayout.buildItems(messages)
        self.isLoadingOlder = isLoadingOlder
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
    private static let calendar = Calendar.autoupdatingCurrent

    static func buildItems(_ messages: [Message]) -> [ConversationScreenItem] {
        guard !messages.isEmpty else { return [] }

        var items: [ConversationScreenItem] = []
        items.reserveCapacity(messages.count * 2)

        for index in messages.indices {
            let current = messages[index]
            let previous = previousMessage(at: index, in: messages)
            // let next = nextMessage(at: index, in: messages)

            if needsDaySeparator(previous: previous, current: current) {
                items.append(.daySeparator(makeDaySeparator(for: current)))
            }

            items.append(.message(
                ConversationMessageContainerItem(
                    message: current,
                    config: .init()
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
            ts: startOfDayTimestamp(for: msg.timestamp),
            title: formatDayTitle(for: msg.timestamp)
        )
    }

    private static func canGroup(lhs: Message?, rhs: Message?) -> Bool {
        guard let lhs, let rhs else { return false }
        guard dayKey(for: lhs.timestamp) == dayKey(for: rhs.timestamp) else { return false }
        guard lhs.senderId == rhs.senderId else { return false }
        return true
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

    private static func formatDayTitle(for timestamp: Int64) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = .autoupdatingCurrent
        formatter.doesRelativeDateFormatting = true
        formatter.setLocalizedDateFormatFromTemplate("d MMMM")
        return formatter.string(from: date(from: timestamp))
    }

    private static func date(from timestamp: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
    }
}

//////////===================================================================
// import another_xmpp_swift
// import Foundation
// import Observation
//
// // MARK: - Model
// @MainActor
// @Observable
// final class ConversationScreenModel {
//     var state: ConversationScreenState
//
//     private let isGroupChat: Bool
//     private let rowsBuilder: ConversationRowsBuilder
//
//     private var messagesByAnchor: [MessageAnchor: Message]
//     private var orderedMessageAnchors: [MessageAnchor]
//
//     init(conversationId: String, isGroupChat: Bool, initialMessages: [Message] = [], rowsBuilder: ConversationRowsBuilder = .init()) {
//         state = ConversationScreenState(conversationId: conversationId)
//         self.isGroupChat = isGroupChat
//         self.rowsBuilder = rowsBuilder
//         messagesByAnchor = [:]
//         orderedMessageAnchors = []
//         replaceAllMessages(initialMessages)
//     }
//
//     var messages: [Message] {
//         orderedMessageAnchors.compactMap { messagesByAnchor[$0] }
//     }
//
//     func message(messageAnchor: MessageAnchor) -> Message? {
//         messagesByAnchor[messageAnchor]
//     }
//
//     func replaceAllMessages(_ messages: [Message]) {
//         messagesByAnchor.removeAll(keepingCapacity: true)
//         orderedMessageAnchors.removeAll(keepingCapacity: true)
//
//         for message in messages {
//             messagesByAnchor[message.anchor] = message
//             orderedMessageAnchors.append(message.anchor)
//         }
//
//         sortMessageIds()
//         rebuildRows()
//     }
//
//     func upsertMessages(_ messages: [Message]) {
//         guard !messages.isEmpty else { return }
//         for message in messages {
//             if let current = messagesByAnchor[message.anchor] {
//                 messagesByAnchor[message.anchor] = preferredMessage(current: current, incoming: message)
//             } else {
//                 messagesByAnchor[message.anchor] = message
//                 orderedMessageAnchors.append(message.anchor)
//             }
//         }
//
//         sortMessageIds()
//         rebuildRows()
//     }
//
//     func prependOlderMessages(_ messages: [Message], didReachOlderEnd: Bool) {
//         state.history.isLoadingOlder = false
//         state.history.didReachOlderEnd = didReachOlderEnd
//         upsertMessages(messages)
//     }
//
//     func appendNewMessages(_ messages: [Message]) {
//         upsertMessages(messages)
//     }
//
//     func setLoadingOlder(_ value: Bool) {
//         state.history.isLoadingOlder = value
//     }
//
//     func setLoadingNewer(_ value: Bool) {
//         state.history.isLoadingNewer = value
//     }
//
//     func rebuildRows() {
//         state.rows = rowsBuilder.buildRows(
//             messages: messages,
//             isGroupChat: isGroupChat
//         )
//     }
//
//     private func sortMessageIds() {
//         orderedMessageAnchors.sort { lhsId, rhsId in
//             guard let lhs = messagesByAnchor[lhsId], let rhs = messagesByAnchor[rhsId] else {
//                 return lhsId < rhsId
//             }
//             return lhs.anchor < rhs.anchor
//         }
//     }
//
//     private func preferredMessage(current: Message, incoming: Message) -> Message {
//         guard current.id == incoming.id else {
//             return incoming
//         }
//
//         let currentScore = richnessScore(for: current)
//         let incomingScore = richnessScore(for: incoming)
//
//         if incomingScore > currentScore {
//             return incoming
//         }
//         if incomingScore < currentScore {
//             return current
//         }
//
//         return incoming.anchor >= current.anchor ? incoming : current
//     }
//
//     private func richnessScore(for message: Message) -> Int {
//         var score = 0
//
//         if let body = message.body, !body.isEmpty {
//             score += 4
//         }
//         if message.oobUrl != nil {
//             score += 2
//         }
//         if message.attachment != nil {
//             score += 3
//         }
//         if message.edited {
//             score += 1
//         }
//         if message.retracted {
//             score += 5
//         }
//
//         switch message.status {
//         case .pending:
//             score += 0
//
//         case .sent:
//             score += 1
//
//         case .delivered:
//             score += 2
//
//         case .failed:
//             score += 1
//         }
//
//         switch message.encryption {
//         case .none:
//             score += 0
//
//         case .omemoEncrypted:
//             score += 1
//
//         case .omemoDecrypted:
//             score += 2
//
//         case .omemoNotForThisDevice:
//             score += 1
//         }
//
//         return score
//     }
// }
//
// // MARK: - Build row state
// extension ConversationScreenModel {
//     func messageRowState(for row: MessageRowPlan) -> ConversationMessageRowState? {
//         guard let message = messagesByAnchor[row.messageAnchor] else {
//             return nil
//         }
//
//         let isSelected = state.interaction.selectedMessageIds.contains(message.id)
//         let isHighlighted = state.interaction.highlightedMessageId == message.id
//         let isSwipeOpen = state.interaction.swipedMessageId == message.id
//
//         return ConversationMessageRowState(
//             row: row,
//             message: message,
//             isSelected: isSelected,
//             isHighlighted: isHighlighted,
//             swipeOffset: 0,
//             isSwipeOpen: isSwipeOpen
//         )
//     }
//
//     func messageRowState(
//         for row: ConversationRowPlan
//     ) -> ConversationMessageRowState? {
//         guard case .message(let messageRow) = row else {
//             return nil
//         }
//
//         return messageRowState(for: messageRow)
//     }
// }
//
// // MARK: - Insets
// extension ConversationScreenModel {
//     func setBaseInsets(_ insets: ConversationEdgeInsets) {
//         state.viewport.baseInsets = insets
//         recomputeViewportInsets()
//     }
//
//     func setKeyboardHeight(_ height: CGFloat) {
//         state.viewport.keyboardHeight = max(0, height)
//         recomputeViewportInsets()
//     }
//
//     func setInputHeight(_ height: CGFloat) {
//         state.viewport.inputHeight = max(0, height)
//         recomputeViewportInsets()
//     }
//
//     func setIsAtBottom(_ value: Bool) {
//         state.viewport.isAtBottom = value
//     }
//
//     func setVisibleRows(topRowId: RowId?, bottomRowId: RowId?) {
//         state.viewport.topVisibleRowId = topRowId
//         state.viewport.bottomVisibleRowId = bottomRowId
//     }
//
//     func scrollToBottom(animated: Bool) {
//         state.viewport.pendingScrollCommand = .scrollToBottom(animated: animated)
//         state.viewport.pendingScrollCommandToken += 1
//     }
//
//     func scrollToRow(rowId: RowId, anchor: ConversationScrollAnchor, animated: Bool) {
//         state.viewport.pendingScrollCommand = .scrollToRow(
//             rowId: rowId,
//             anchor: anchor,
//             animated: animated
//         )
//         state.viewport.pendingScrollCommandToken += 1
//     }
//
//     func clearPendingScrollCommand() {
//         state.viewport.pendingScrollCommand = nil
//     }
//
//     func setProgrammaticScrollInFlight(_ value: Bool) {
//         state.viewport.isPerformingProgrammaticScroll = value
//     }
//
//     private func recomputeViewportInsets() {
//         let baseInsets = state.viewport.baseInsets
//
//         state.viewport.contentInsets = ConversationEdgeInsets(
//             top: baseInsets.top,
//             left: baseInsets.left,
//             bottom: baseInsets.bottom + state.viewport.keyboardHeight + state.viewport.inputHeight,
//             right: baseInsets.right
//         )
//     }
// }
//
// // MARK: - Consuming
// extension ConversationScreenModel {
//     func consumePendingListUpdate() {
//         state.pendingListUpdate = nil
//     }
//
//     func consumePendingScrollCommand() {
//         state.viewport.pendingScrollCommand = nil
//     }
//
//     func consumeListSideEffects() {
//         consumePendingListUpdate()
//         consumePendingScrollCommand()
//     }
// }
