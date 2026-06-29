import another_xmpp
import SwiftUI

// MARK: - Phase
enum ChatPhase {
    case idle
    case initialLoading
    case loadingOlder
}

// MARK: - Model
@MainActor final class ChatViewModel: ObservableObject {
    @Published private(set) var items: [ChatScreenItem] = []
    @Published private(set) var chatPhase: ChatPhase = .idle
    @Published private(set) var initialPageLoadedToken: UInt64 = 0

    @Published private(set) var subtitle: String = "inactive"

    private let appEnv: AppEnvironment
    private let owner: BareJID
    private let chat: ChatSummary
    private var eventsTask: Task<Void, Never>?
    private var messages: [Message] = []
    private var shouldConsumeHistoryExtension = false
    private let pageSize = 50

    init(appEnv: AppEnvironment, owner: BareJID, chat: ChatSummary) {
        self.appEnv = appEnv
        self.owner = owner
        self.chat = chat
    }

    deinit {
        eventsTask?.cancel()
    }

    var isInitialLoading: Bool {
        chatPhase == .initialLoading
    }

    var isLoadingOlder: Bool {
        chatPhase == .loadingOlder
    }

    var title: String {
        chat.title ?? "Chat"
    }

    var canStartCall: Bool {
        directPeer != nil
    }

    func startCall(media: JingleMedia) {
        guard let peer = directPeer else { return }
        appEnv.calls.startOutgoing(
            owner: owner,
            peer: peer,
            name: title,
            media: media
        )
    }

    func start() async {
        guard eventsTask == nil else { return }

        chatPhase = .initialLoading
        shouldConsumeHistoryExtension = false
        messages = []
        rebuildItems()

        let events = await appEnv.clients.eventsStream()
        startListeningEvents(events)

        await loadInitial()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        shouldConsumeHistoryExtension = false
    }

    func loadOlder() {
        guard chatPhase != .initialLoading else { return }
        guard chatPhase != .loadingOlder else { return }
        guard let oldestAnchor = messages.first?.anchor else { return }

        chatPhase = .loadingOlder
        shouldConsumeHistoryExtension = true
        Task {
            await requestMessages(anchor: oldestAnchor, type: .older)
        }
    }

    func sendText(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let dialogId else { return }

        let appClients = appEnv.clients
        let owner = owner

        Task.detached {
            try? await appClients.send(.init(
                owner: owner,
                action: .messages(.sendText(to: dialogId, body: text))
            ))
        }
    }
}

// MARK: - Loading and events
private extension ChatViewModel {
    func startListeningEvents(_ events: AsyncStream<ClientRuntimeEvent>) {
        let owner = owner

        eventsTask = Task { [weak self, owner] in
            for await runtimeEvent in events {
                guard runtimeEvent.owner == owner else { continue }
                await self?.handle(runtimeEvent.event)
            }
        }
    }

    func loadInitial() async {
        guard chatPhase != .loadingOlder else { return }
        chatPhase = .initialLoading
        await requestMessages(anchor: nil, type: .older)
    }

    func requestMessages(anchor: MessageAnchor?, type: MessagePageDirection) async {
        guard let dialogId else {
            chatPhase = .idle
            return
        }
        do {
            try await appEnv.clients.send(.init(
                owner: owner,
                action: .messages(.loadPage(
                    dialogId: dialogId,
                    anchor: anchor,
                    direction: type,
                    limit: pageSize
                ))
            ))
        } catch {
            if chatPhase == .initialLoading || chatPhase == .loadingOlder {
                chatPhase = .idle
            }
        }
    }

    func handle(_ event: ClientEvent) async {
        guard let currentDialogId = dialogId else { return }

        switch event {
        case let .messages(.pageLoaded(dialogId, messages, direction)):
            guard dialogId == currentDialogId else { return }
            applyFetchedMessages(messages, type: direction)

        case let .messages(.historyExtended(dialogId, anchor, direction)):
            guard dialogId == currentDialogId else { return }
            guard shouldConsumeHistoryExtension else { return }

            shouldConsumeHistoryExtension = false
            chatPhase = .loadingOlder

            let pageAnchor: MessageAnchor?
            if direction == .older {
                pageAnchor = messages.first?.anchor
            } else {
                pageAnchor = anchor
            }

            await requestMessages(anchor: pageAnchor, type: direction)

        case let .messages(.queued(message)):
            guard message.dialogId == currentDialogId else { return }
            merge([message], replaceExisting: false)

        case let .messages(.received(message)):
            guard message.dialogId == currentDialogId else { return }
            merge([message], replaceExisting: false)

        case let .messages(.updated(message)):
            guard message.dialogId == currentDialogId else { return }
            applyUpdatedMessage(message)

        case let .messages(.chatStateChanged(_, state)):
            switch state {
            case .active: subtitle = L10n.Chat.Status.active
            case .composing: subtitle = L10n.Chat.Status.composing
            default: subtitle = L10n.Chat.Status.inactive
            }

        default:
            break
        }
    }
}

// MARK: - Messages merging
private extension ChatViewModel {
    var directPeer: BareJID? {
        if case let .direct(jid) = chat.source {
            return jid
        }
        return nil
    }

    var dialogId: BareJID? {
        switch chat.source {
        case let .direct(jid):
            return jid

        case let .muc(jid):
            return jid

        case let .mix(jid):
            return jid

        // PubSub channels do not map to message pages yet.
        case .pubsub:
            return nil
        }
    }

    func applyFetchedMessages(_ fetchedMessages: [Message], type: MessagePageDirection) {
        let wasInitialLoading = chatPhase == .initialLoading

        merge(
            fetchedMessages,
            replaceExisting: false
        )

        if wasInitialLoading {
            chatPhase = .idle
            initialPageLoadedToken &+= 1
            return
        }

        if chatPhase == .loadingOlder, type == .older {
            chatPhase = .idle
        }
    }

    func applyUpdatedMessage(_ message: Message) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[index] = message
        messages.sort { $0.anchor < $1.anchor }
        rebuildItems()
    }

    func rebuildItems() {
        items = ChatScreenLayout.buildItems(messages)
    }

    func merge(_ incomingMessages: [Message], replaceExisting: Bool) {
        var mergedByAnchor: [MessageAnchor: Message] = [:]
        mergedByAnchor.reserveCapacity(messages.count + incomingMessages.count)

        for message in messages {
            mergedByAnchor[message.anchor] = message
        }

        for incomingMessage in incomingMessages {
            let currentMessage = mergedByAnchor[incomingMessage.anchor]

            if replaceExisting {
                mergedByAnchor[incomingMessage.anchor] = incomingMessage
            } else {
                mergedByAnchor[incomingMessage.anchor] = preferredMessage(
                    currentMessage,
                    incomingMessage
                )
            }
        }

        messages = mergedByAnchor.values.sorted { $0.anchor < $1.anchor }
        rebuildItems()
    }

    func preferredMessage(_ currentMessage: Message?, _ incomingMessage: Message) -> Message {
        guard let currentMessage else { return incomingMessage }

        let currentScore = richnessScore(currentMessage)
        let incomingScore = richnessScore(incomingMessage)

        guard currentScore != incomingScore else {
            return currentMessage
        }

        return incomingScore > currentScore ? incomingMessage : currentMessage
    }

    private func richnessScore(_ message: Message) -> Int {
        let encryptionScore: Int

        if let encryption = message.attachment?.encryption {
            encryptionScore = encryption == FileEncryption.none ? 0 : 4
        } else {
            encryptionScore = 0
        }

        return (message.body == nil ? 0 : 1)
            + (message.oobURL == nil ? 0 : 1)
            + (message.attachment?.id == nil ? 0 : 4)
            + encryptionScore
            + (message.attachment == nil ? 0 : 6)
            + (message.encryption == .none ? 0 : 1)
    }
}
