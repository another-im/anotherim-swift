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
    private var conversationType: ConversationType = .chat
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
                    conversationType = state.conversation.current?.type ?? .chat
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

        let sorted = messages.sorted { $0.anchor < $1.anchor }

        var result: [ConversationCell] = []
        result.reserveCapacity(sorted.count)

        var currentDay: Date?
        var currentSender: String?
        var bufferedGroup: [Message] = []

        func flushGroupIfNeeded() {
            guard !bufferedGroup.isEmpty else { return }
            result.append(.messages(type: conversationType, bufferedGroup))
            bufferedGroup.removeAll(keepingCapacity: true)
            currentSender = nil
        }

        for message in sorted {
            let day = calendar.startOfDay(for: dateFromServerTimestamp(message.ts))

            if currentDay != day {
                flushGroupIfNeeded()
                result.append(.dateHeader(day))
                currentDay = day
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

    private func dateFromServerTimestamp(_ timestamp: Int64) -> Date {
        let seconds: TimeInterval = timestamp > 50_000_000_000
            ? TimeInterval(timestamp) / 1000.0
            : TimeInterval(timestamp)
        return Date(timeIntervalSince1970: seconds)
    }
}
