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
    func update(with cells: [ConversationCell], isInitial: Bool, requiresIsolatedProcess: Bool)
    func prepareForSendingMessage()
}

// MARK: - Realisation

@MainActor
final class DefaultChatController: ChatController {
    private var streamTask: Task<Void, Never>?

    weak var delegate: ChatControllerDelegate?

    private var conversationId: String?
    private var conversation: Conversation?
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
                    conversation = state.conversation.current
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

        let oldestAnchor = messages
            .lazy
            .map(\.anchor)
            .min()

        await appStore.send(
            .conversation(
                .getMessages(
                    dialogId: conversationId,
                    anchor: oldestAnchor,
                    anchorType: .backward
                )
            )
        )
    }

    private func repopulateMessages(requiresIsolatedProcess: Bool = false) {
        let isInitial = messages.count <= Const.messagesLimitSize
        let cells = propagateLatestMessages()
        delegate?.update(with: cells, isInitial: isInitial, requiresIsolatedProcess: requiresIsolatedProcess)
    }

    private func propagateLatestMessages() -> [ConversationCell] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent

        let sorted = messages.sorted { $0.ts < $1.ts }

        var result: [ConversationCell] = []
        result.reserveCapacity(sorted.count + 8)

        var currentDay: Date?
        var currentSender: String?
        var bufferedGroup: [Message] = []

        func flushGroupIfNeeded() {
            guard let conversation, !bufferedGroup.isEmpty else { return }
            result.append(.messages(conv: conversation, bufferedGroup))
            bufferedGroup.removeAll(keepingCapacity: true)
        }

        for message in sorted {
            let messageDate = ChatDateFormatting.dateFromServerTimestamp(message.ts)
            let day = calendar.startOfDay(for: messageDate)

            if currentDay != day {
                flushGroupIfNeeded()
                result.append(.dateHeader(day))
                currentDay = day
                currentSender = nil
            }

            if currentSender == message.from {
                bufferedGroup.append(message)
            } else {
                flushGroupIfNeeded()
                currentSender = message.from
                bufferedGroup = [message]
            }
        }
        flushGroupIfNeeded()

        return result
    }
}
