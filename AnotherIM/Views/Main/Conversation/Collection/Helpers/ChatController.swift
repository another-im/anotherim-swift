import another_xmpp_swift
import Collections
import Foundation

// MARK: - Protocols

@MainActor
protocol ChatController {
    func loadPreviousMessages() async
}

@MainActor
protocol ChatControllerDelegate: AnyObject {
    func update(with sections: [ConversationSection], isInitial: Bool, requiresIsolatedProcess: Bool)
    func prepareForSendingMessage()
}

// MARK: - Realisation

@MainActor
final class DefaultChatController: ChatController {
    private var streamTask: Task<Void, Never>?

    weak var delegate: ChatControllerDelegate?

    private var conversationId: String?
    private var loadingState: ConversationState.LoadingState = .idle
    private var messages: OrderedSet<Message> = .init()

    // MARK: - Initialization

    init() {
        startStream()
    }

    deinit {
        streamTask?.cancel()
    }

    // MARK: - State Management

    private func startStream() {
        guard streamTask == nil else { return }

        streamTask = Task { [weak self] in
            guard let self else { return }
            for await state in await appStore.stateStream() {
                if conversationId != state.conversation.current?.id {
                    conversationId = state.conversation.current?.id
                }
                if messages != state.conversation.messages {
                    messages = state.conversation.messages
                }
                loadingState = state.conversation.loadingState

                fetchLoadingState()
            }
        }
    }

    private func fetchLoadingState() {
        switch loadingState {
        case .loaded:
            repopulateMessages()

        case .sending:
            delegate?.prepareForSendingMessage()

        default:
            break
        }
    }

    // MARK: - Messages

    func loadPreviousMessages() async {
        guard let conversationId else { return }
        await appStore.send(.conversation(.getMessages(dialogId: conversationId, anchor: messages.first?.anchor, anchorType: .backward)))
    }

    private func propagateLatestMessages() -> [ConversationSection] {
        let groupedMessages = Dictionary(grouping: messages) { message in
            Calendar.current.startOfDay(for: message.dt)
        }
        let sortedDates = groupedMessages.keys.sorted()

        let sections: [ConversationSection] = sortedDates.enumerated().map { index, date in
            let msgsForDate = groupedMessages[date] ?? []

            let messageGroups: [[Message]] = msgsForDate.reduce(into: [[Message]]()) { result, message in
                if let lastGroup = result.last, lastGroup.last?.from == message.from {
                    result[result.count - 1].append(message)
                } else {
                    result.append([message])
                }
            }

            let cells: [ConversationCell] = [.dateHeader(date)] + messageGroups.map { .messageGroup($0) }

            return ConversationSection(
                id: index,
                cells: cells
            )
        }

        return sections
    }

    private func repopulateMessages(
        requiresIsolatedProcess: Bool = false
    ) {
        let isInitial = messages.count <= Const.messagesLimitSize
        let sections = propagateLatestMessages()
        delegate?.update(
            with: sections,
            isInitial: isInitial,
            requiresIsolatedProcess: requiresIsolatedProcess
        )
    }
}
