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
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent

        let messagesByDayStart: [Date: [Message]] = Dictionary(grouping: messages) { message in
            calendar.startOfDay(for: message.dt)
        }

        let sortedDayStarts: [Date] = messagesByDayStart.keys.sorted()

        let sections: [ConversationSection] = sortedDayStarts.map { dayStart in
            let messagesForDay = messagesByDayStart[dayStart, default: []]

            let groupedBySender: [[Message]] = messagesForDay.reduce(into: []) { messageGroups, message in
                if
                    let lastGroup = messageGroups.last,
                    let lastMessage = lastGroup.last,
                    lastMessage.from == message.from {
                    messageGroups[messageGroups.count - 1].append(message)
                } else {
                    messageGroups.append([message])
                }
            }

            let sectionCells: [ConversationCell] = [.dateHeader(dayStart)] + groupedBySender.map { .messageGroup($0) }
            let sectionId = Int64(dayStart.timeIntervalSince1970)

            return ConversationSection(
                id: sectionId,
                cells: sectionCells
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
