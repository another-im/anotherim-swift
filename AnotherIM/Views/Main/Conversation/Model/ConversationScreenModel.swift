import another_xmpp_swift
import Foundation
import Observation

// MARK: - Model
@MainActor
@Observable
final class ConversationScreenModel {
    var state: ConversationScreenState

    private let isGroupChat: Bool
    private let rowsBuilder: ConversationRowsBuilder

    private var messagesByAnchor: [MessageAnchor: Message]
    private var orderedMessageAnchors: [MessageAnchor]

    init(conversationId: String, isGroupChat: Bool, initialMessages: [Message] = [], rowsBuilder: ConversationRowsBuilder = .init()) {
        state = ConversationScreenState(conversationId: conversationId)
        self.isGroupChat = isGroupChat
        self.rowsBuilder = rowsBuilder
        messagesByAnchor = [:]
        orderedMessageAnchors = []
        replaceAllMessages(initialMessages)
    }

    var messages: [Message] {
        orderedMessageAnchors.compactMap { messagesByAnchor[$0] }
    }

    func message(messageAnchor: MessageAnchor) -> Message? {
        messagesByAnchor[messageAnchor]
    }

    func replaceAllMessages(_ messages: [Message]) {
        messagesByAnchor.removeAll(keepingCapacity: true)
        orderedMessageAnchors.removeAll(keepingCapacity: true)

        for message in messages {
            messagesByAnchor[message.anchor] = message
            orderedMessageAnchors.append(message.anchor)
        }

        sortMessageIds()
        rebuildRows()
    }

    func upsertMessages(_ messages: [Message]) {
        guard !messages.isEmpty else { return }
        for message in messages {
            if let current = messagesByAnchor[message.anchor] {
                messagesByAnchor[message.anchor] = preferredMessage(current: current, incoming: message)
            } else {
                messagesByAnchor[message.anchor] = message
                orderedMessageAnchors.append(message.anchor)
            }
        }

        sortMessageIds()
        rebuildRows()
    }

    func prependOlderMessages(_ messages: [Message], didReachOlderEnd: Bool) {
        state.history.isLoadingOlder = false
        state.history.didReachOlderEnd = didReachOlderEnd
        upsertMessages(messages)
    }

    func appendNewMessages(_ messages: [Message]) {
        upsertMessages(messages)
    }

    func setLoadingOlder(_ value: Bool) {
        state.history.isLoadingOlder = value
    }

    func setLoadingNewer(_ value: Bool) {
        state.history.isLoadingNewer = value
    }

    func rebuildRows() {
        state.rows = rowsBuilder.buildRows(
            messages: messages,
            isGroupChat: isGroupChat
        )
    }

    private func sortMessageIds() {
        orderedMessageAnchors.sort { lhsId, rhsId in
            guard let lhs = messagesByAnchor[lhsId], let rhs = messagesByAnchor[rhsId] else {
                return lhsId < rhsId
            }
            return lhs.anchor < rhs.anchor
        }
    }

    private func preferredMessage(current: Message, incoming: Message) -> Message {
        guard current.id == incoming.id else {
            return incoming
        }

        let currentScore = richnessScore(for: current)
        let incomingScore = richnessScore(for: incoming)

        if incomingScore > currentScore {
            return incoming
        }
        if incomingScore < currentScore {
            return current
        }

        return incoming.anchor >= current.anchor ? incoming : current
    }

    private func richnessScore(for message: Message) -> Int {
        var score = 0

        if let body = message.body, !body.isEmpty {
            score += 4
        }
        if message.oobUrl != nil {
            score += 2
        }
        if message.attachment != nil {
            score += 3
        }
        if message.edited {
            score += 1
        }
        if message.retracted {
            score += 5
        }

        switch message.status {
        case .pending:
            score += 0

        case .sent:
            score += 1

        case .delivered:
            score += 2

        case .failed:
            score += 1
        }

        switch message.encryption {
        case .none:
            score += 0

        case .omemoEncrypted:
            score += 1

        case .omemoDecrypted:
            score += 2

        case .omemoNotForThisDevice:
            score += 1
        }

        return score
    }
}

// MARK: - Build row state
extension ConversationScreenModel {
    func messageRowState(for row: MessageRowPlan) -> ConversationMessageRowState? {
        guard let message = messagesByAnchor[row.messageAnchor] else {
            return nil
        }

        let isSelected = state.interaction.selectedMessageIds.contains(message.id)
        let isHighlighted = state.interaction.highlightedMessageId == message.id
        let isSwipeOpen = state.interaction.swipedMessageId == message.id

        return ConversationMessageRowState(
            row: row,
            message: message,
            isSelected: isSelected,
            isHighlighted: isHighlighted,
            swipeOffset: 0,
            isSwipeOpen: isSwipeOpen
        )
    }

    func messageRowState(
        for row: ConversationRowPlan
    ) -> ConversationMessageRowState? {
        guard case .message(let messageRow) = row else {
            return nil
        }

        return messageRowState(for: messageRow)
    }
}

// MARK: - Insets
extension ConversationScreenModel {
    func setBaseInsets(_ insets: ConversationEdgeInsets) {
        state.viewport.baseInsets = insets
        recomputeViewportInsets()
    }

    func setKeyboardHeight(_ height: CGFloat) {
        state.viewport.keyboardHeight = max(0, height)
        recomputeViewportInsets()
    }

    func setInputHeight(_ height: CGFloat) {
        state.viewport.inputHeight = max(0, height)
        recomputeViewportInsets()
    }

    func setIsAtBottom(_ value: Bool) {
        state.viewport.isAtBottom = value
    }

    func setVisibleRows(topRowId: RowId?, bottomRowId: RowId?) {
        state.viewport.topVisibleRowId = topRowId
        state.viewport.bottomVisibleRowId = bottomRowId
    }

    func scrollToBottom(animated: Bool) {
        state.viewport.pendingScrollCommand = .scrollToBottom(animated: animated)
        state.viewport.pendingScrollCommandToken += 1
    }

    func scrollToRow(rowId: RowId, anchor: ConversationScrollAnchor, animated: Bool) {
        state.viewport.pendingScrollCommand = .scrollToRow(
            rowId: rowId,
            anchor: anchor,
            animated: animated
        )
        state.viewport.pendingScrollCommandToken += 1
    }

    func clearPendingScrollCommand() {
        state.viewport.pendingScrollCommand = nil
    }

    func setProgrammaticScrollInFlight(_ value: Bool) {
        state.viewport.isPerformingProgrammaticScroll = value
    }

    private func recomputeViewportInsets() {
        let baseInsets = state.viewport.baseInsets

        state.viewport.contentInsets = ConversationEdgeInsets(
            top: baseInsets.top,
            left: baseInsets.left,
            bottom: baseInsets.bottom + state.viewport.keyboardHeight + state.viewport.inputHeight,
            right: baseInsets.right
        )
    }
}

// MARK: - Consuming
extension ConversationScreenModel {
    func consumePendingListUpdate() {
        state.pendingListUpdate = nil
    }

    func consumePendingScrollCommand() {
        state.viewport.pendingScrollCommand = nil
    }

    func consumeListSideEffects() {
        consumePendingListUpdate()
        consumePendingScrollCommand()
    }
}
