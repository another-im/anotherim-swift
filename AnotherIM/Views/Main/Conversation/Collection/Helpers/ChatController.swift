import Foundation
import another_xmpp_swift

// MARK: - Protocols

@MainActor
protocol ChatController {
    func loadPreviousMessages() async
    func sendMessage(_ message: Message) async
}

@MainActor
protocol ChatControllerDelegate: AnyObject {
    func update(with sections: [ConversationSection], isInitial: Bool, requiresIsolatedProcess: Bool)
}

// MARK: - Realisation

@MainActor
final class DefaultChatController: ChatController {
    private var streamTask: Task<Void, Never>?

    weak var delegate: ChatControllerDelegate?

    private var conversationId: String?
    private var loadingState: ConversationState.LoadingState = .idle
    private var messages: [Message] = []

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
                conversationId = state.conversation.current?.id
                messages = state.conversation.messages

                if state.conversation.loadingState != loadingState {
                    fetchLoadingState(newState: state.conversation.loadingState)
                }
            }
        }
    }

    private func fetchLoadingState(newState: ConversationState.LoadingState) {
        switch newState {
        case .loaded:
            repopulateMessages(isInitial: loadingState == .loadingInitial)

        default:
            break
        }

        loadingState = newState
    }

    // MARK: - Messages

    func loadPreviousMessages() async {
        guard let conversationId else { return }
        await appStore.send(.conversation(.getMessages(dialogId: conversationId, anchor: messages.first?.anchor, anchorType: .backward)))
    }

    func sendMessage(_ message: Message) async {
        guard let text = message.body else { return }
        await appStore.send(.conversation(.sendText(text)))
    }

    private func propagateLatestMessages() -> [ConversationSection] {
        let groupedMessages = Dictionary(grouping: messages) { message in
            Calendar.current.startOfDay(for: message.dt)
        }
        let sortedDates = groupedMessages.keys.sorted()

        let sections: [ConversationSection] = sortedDates.enumerated().map { index, date in
            let msgsForDate = groupedMessages[date] ?? []
            let cells: [ConversationCell] = msgsForDate.map { .message($0) }

            return ConversationSection(
                id: index,
                date: date,
                cells: cells
            )
        }

        return sections
    }

    private func repopulateMessages(
        isInitial: Bool,
        requiresIsolatedProcess: Bool = false
    ) {
        let sections = propagateLatestMessages()
        delegate?.update(
            with: sections,
            isInitial: isInitial,
            requiresIsolatedProcess: requiresIsolatedProcess
        )
    }
}
