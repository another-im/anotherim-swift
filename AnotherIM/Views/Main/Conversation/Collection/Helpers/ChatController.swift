import Foundation
import another_xmpp_swift

// MARK: - Protocols

@MainActor
protocol ChatController {
    func loadPreviousMessages() async -> [ConversationSection]
    func sendMessage(_ message: Message) async -> [ConversationSection]
}

@MainActor
protocol ChatControllerDelegate: AnyObject {
    func update(with sections: [ConversationSection], requiresIsolatedProcess: Bool)
}

// MARK: - Realisation

@MainActor
final class DefaultChatController: ChatController {
    private var streamTask: Task<Void, Never>?

    weak var delegate: ChatControllerDelegate?

    private var conversation: Conversation?
    private var messages: [Message] = []

    init() {
        startStream()
    }

    deinit {
        streamTask?.cancel()
    }

    private func startStream() {
        guard streamTask == nil else { return }

        streamTask = Task { [weak self] in
            guard let self else { return }
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                messages = state.conversation.messages
                await repopulateMessages()
            }
        }
    }

    func loadPreviousMessages() async -> [ConversationSection] {
        guard let conversation else { return [] }
        await appStore.send(.conversation(.getMessages(dialogId: conversation.id, anchor: messages.first?.anchor, anchorType: .backward)))
        return await propagateLatestMessages()
    }

    func sendMessage(_ message: Message) async -> [ConversationSection] {
        return []
    }

    private func propagateLatestMessages() async -> [ConversationSection] {
        let snapshot = messages.sorted { $0.dt < $1.dt }

        let grouped = Dictionary(grouping: snapshot) { message in
            Calendar.current.startOfDay(for: message.dt)
        }
        let sortedDates = grouped.keys.sorted()

        let sections: [ConversationSection] = sortedDates.enumerated().map { index, date in
            let msgsForDate = grouped[date] ?? []
            let cells: [ConversationCell] = msgsForDate.map { .message($0) }

            return ConversationSection(
                id: index,
                date: date,
                cells: cells
            )
        }

        return sections
    }

    private func repopulateMessages(requiresIsolatedProcess: Bool = false) async {
        let sections = await propagateLatestMessages()
        delegate?.update(with: sections, requiresIsolatedProcess: requiresIsolatedProcess)
    }
}
