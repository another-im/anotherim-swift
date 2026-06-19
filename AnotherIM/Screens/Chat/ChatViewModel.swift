import another_xmpp
import SwiftUI

@MainActor final class ChatViewModel: ObservableObject {
    @Published private(set) var some = ""

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func start() async {
        guard eventsTask == nil else { return }

        // allChats = await appEnv.clients.chatsSnapshots()
        // applyFilter()
        //
        // eventsTask = Task {
        //     let events = await appEnv.clients.eventsStream()
        //
        //     for await runtimeEvent in events {
        //         guard shouldReloadChats(for: runtimeEvent.event) else {
        //             continue
        //         }
        //
        //         let chats = await appEnv.clients.chatsSnapshots()
        //         updateChats(chats: chats)
        //     }
        // }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }
}

// import another_xmpp_swift
// import Foundation
// import SwiftUI
//
// // MARK: - Model
// @MainActor final class ConversationScreenModel: ObservableObject {
//     @Published private(set) var items: [ConversationScreenItem] = []
//     @Published private(set) var isLoadingOlder: Bool = false
//
//     @Published private(set) var convStatus: String = ""
//     @Published private(set) var participant: String = ""
//
//     func rebuild(_ messages: [Message], _ isLoadingOlder: Bool) {
//         items = ConversationScreenLayout.buildItems(messages)
//         self.isLoadingOlder = isLoadingOlder
//     }
//
//     func updInfo(_ state: ConversationState) {
//         participant = state.dialogId ?? L10n.Conversation.title
//         convStatus = state.participantState.rawValue
//     }
//
//     func loadOlder() {
//         guard !isLoadingOlder else {
//             return
//         }
//
//         isLoadingOlder = true
//
//         Task {
//             await appStore.send(.conversation(.loadOlder))
//         }
//     }
// }
//
// // MARK: - Build
// enum ConversationScreenLayout {
//     private enum GroupPosition {
//         case single
//         case middle
//         case first
//         case last
//     }
//
//     private static let calendar = Calendar.autoupdatingCurrent
//
//     static func buildItems(_ messages: [Message]) -> [ConversationScreenItem] {
//         guard !messages.isEmpty else { return [] }
//
//         var items: [ConversationScreenItem] = []
//         items.reserveCapacity(messages.count * 2)
//
//         for index in messages.indices {
//             let current = messages[index]
//             let previous = previousMessage(at: index, in: messages)
//             let next = nextMessage(at: index, in: messages)
//
//             if needsDaySeparator(previous: previous, current: current) {
//                 items.append(.daySeparator(makeDaySeparator(for: current)))
//             }
//
//             let groupPosition = makeGroupPosition(
//                 previous: previous,
//                 current: current,
//                 next: next,
//                 calendar: calendar
//             )
//
//             let isGroupChat = true // TODO: for now (for testing) avatars always be visible, even 1-to-1 chats
//             let isOwn = current.direction == .outbound
//
//             items.append(.message(
//                 ConversationMessageContainerItem(
//                     message: current,
//                     config: .init(
//                         senderDisplayName: current.senderId,
//                         showsSenderName: shouldShowSenderName(
//                             isGroupChat: isGroupChat,
//                             isOwn: isOwn,
//                             groupPosition: groupPosition
//                         ),
//                         showsAvatar: shouldShowAvatar(
//                             isGroupChat: isGroupChat,
//                             isOwn: isOwn,
//                             groupPosition: groupPosition
//                         ),
//                         reservesAvatarSpace: isGroupChat
//                     )
//                 )
//             ))
//         }
//
//         return items
//     }
//
//     private static func previousMessage(at index: Int, in messages: [Message]) -> Message? {
//         guard index > messages.startIndex else { return nil }
//         return messages[index - 1]
//     }
//
//     private static func nextMessage(at index: Int, in messages: [Message]) -> Message? {
//         guard index < messages.index(before: messages.endIndex) else { return nil }
//         return messages[index + 1]
//     }
//
//     private static func isEarlier(lhs: Message, rhs: Message) -> Bool {
//         if lhs.dt != rhs.dt {
//             return lhs.dt < rhs.dt
//         }
//         return lhs.id < rhs.id
//     }
//
//     private static func needsDaySeparator(previous: Message?, current: Message) -> Bool {
//         guard let previous else { return true }
//         return dayKey(for: previous.ts) != dayKey(for: current.ts)
//     }
//
//     private static func makeDaySeparator(for msg: Message) -> ConversationDaySeparatorItem {
//         let dayKey = dayKey(for: msg.timestamp)
//         return ConversationDaySeparatorItem(
//             id: "day-\(dayKey)",
//             ts: startOfDayTimestamp(for: msg.timestamp)
//         )
//     }
//
//     private static func dayKey(for timestamp: Int64) -> String {
//         let components = calendar.dateComponents(
//             [.year, .month, .day],
//             from: date(from: timestamp)
//         )
//
//         let year = components.year ?? 0
//         let month = components.month ?? 0
//         let day = components.day ?? 0
//
//         return String(format: "%04d-%02d-%02d", year, month, day)
//     }
//
//     private static func startOfDayTimestamp(for timestamp: Int64) -> Int64 {
//         let dayStart = calendar.startOfDay(for: date(from: timestamp))
//         return Int64(dayStart.timeIntervalSince1970 * 1000)
//     }
//
//     private static func date(from timestamp: Int64) -> Date {
//         Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
//     }
//
//     private static func makeGroupPosition(previous: Message?, current: Message, next: Message?, calendar: Calendar) -> GroupPosition {
//         let joinsPrevious = canGroup(
//             lhs: previous,
//             rhs: current,
//             calendar: calendar
//         )
//         let joinsNext = canGroup(
//             lhs: current,
//             rhs: next,
//             calendar: calendar
//         )
//
//         switch (joinsPrevious, joinsNext) {
//         case (false, false):
//             return .single
//
//         case (false, true):
//             return .first
//
//         case (true, true):
//             return .middle
//
//         case (true, false):
//             return .last
//         }
//     }
//
//     private static func canGroup(lhs: Message?, rhs: Message?, calendar: Calendar) -> Bool {
//         guard let lhs, let rhs else { return false }
//         guard lhs.senderId == rhs.senderId else { return false }
//         return isSameDay(
//             lhs: lhs.ts,
//             rhs: rhs.ts,
//             calendar: calendar
//         )
//     }
//
//     private static func isSameDay(lhs: Int64, rhs: Int64, calendar: Calendar) -> Bool {
//         calendar.isDate(
//             date(from: lhs),
//             inSameDayAs: date(from: rhs)
//         )
//     }
//
//     private static func shouldShowAvatar(isGroupChat: Bool, isOwn: Bool, groupPosition: GroupPosition) -> Bool {
//         guard isGroupChat, !isOwn else { return false }
//         switch groupPosition {
//         case .single, .last:
//             return true
//
//         case .first, .middle:
//             return false
//         }
//     }
//
//     private static func shouldShowSenderName(isGroupChat: Bool, isOwn: Bool, groupPosition: GroupPosition) -> Bool {
//         guard isGroupChat, !isOwn else { return false }
//         switch groupPosition {
//         case .single, .first:
//             return true
//
//         case .middle, .last:
//             return false
//         }
//     }
// }

//==================== OLD REDUCER ====================================================
// import another_tca_swift
// import another_xmpp_swift
// import Foundation
//
// enum ConversationReducer {
//     static func reduce(state: AppState, action: AppAction) -> AppState {
//         var state = state
//
//         switch action {
//         case .conversation(.open(let dialogId, let ownerBareJid)):
//             state.conversationState.windowGeneration &+= 1
//             state.conversationState.dialogId = dialogId
//             state.conversationState.ownerBareJid = ownerBareJid
//             state.conversationState.messages = []
//             state.conversationState.isInitialLoading = true
//             state.conversationState.isLoadingOlder = false
//
//         case .conversation(.close):
//             let generation = state.conversationState.windowGeneration &+ 1
//             state.conversationState = .init(windowGeneration: generation)
//
//         case .conversation(.commitWindow(let commit)):
//             guard state.conversationState.windowGeneration == commit.windowGeneration else { break }
//             state.conversationState.messages = commit.messages
//             state.conversationState.isInitialLoading = commit.isInitialLoading
//             state.conversationState.isLoadingOlder = commit.isLoadingOlder
//
//         case .conversation(.participantStateUpdated(let pState)):
//             state.conversationState.participantState = pState
//
//         default:
//             break
//         }
//
//         return state
//     }
//
//     static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
//         switch action {
//         case .conversation(let action):
//             return await processConversation(state: state, action: action, env: env)
//
//         case .clients(.clientEventReceived(let bareJid, let event)):
//             switch event {
//             case .messages(let messagesEvent):
//                 return await processMessagesEvent(state: state, bareJid: bareJid, event: messagesEvent, env: env)
//
//             case .conversations(.chatStateUpdated(let chatState)):
//                 return .just(.conversation(.participantStateUpdated(chatState)))
//
//             default:
//                 return .none
//             }
//
//         default:
//             return .none
//         }
//     }
// }
//
// private extension ConversationReducer {
//     static func processConversation(state: AppState, action: AppAction.ConversationAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
//         switch action {
//         case .open:
//             guard
//                 let dialogId = state.conversationState.dialogId,
//                 let ownerBareJid = state.conversationState.ownerBareJid
//             else { return .none }
//
//             return .just(.clients(.clientSend(bareJid: ownerBareJid, action: .messages(.getMessages(
//                 dialogId: dialogId,
//                 anchor: nil,
//                 type: .backward,
//                 limit: Const.msgHistoryPageSize
//             )))))
//
//         case .close, .commitWindow:
//             return .none
//
//         case .loadInitial:
//             guard
//                 let dialogId = state.conversationState.dialogId,
//                 let ownerBareJid = state.conversationState.ownerBareJid,
//                 !state.conversationState.isInitialLoading
//             else { return .none }
//
//             return .seq([
//                 .conversation(.commitWindow(.init(
//                     windowGeneration: state.conversationState.windowGeneration,
//                     messages: state.conversationState.messages,
//                     isInitialLoading: true,
//                     isLoadingOlder: false
//                 ))),
//                 .clients(.clientSend(bareJid: ownerBareJid, action: .messages(.getMessages(
//                     dialogId: dialogId,
//                     anchor: nil,
//                     type: .backward,
//                     limit: Const.msgHistoryPageSize
//                 ))))
//             ])
//
//         case .loadOlder:
//             guard
//                 let dialogId = state.conversationState.dialogId,
//                 let ownerBareJid = state.conversationState.ownerBareJid,
//                 !state.conversationState.isInitialLoading,
//                 !state.conversationState.isLoadingOlder
//             else { return .none }
//
//             guard let anchor = state.conversationState.messages.first?.anchor else {
//                 return .just(.conversation(.loadInitial))
//             }
//
//             return .seq([
//                 .conversation(.commitWindow(.init(
//                     windowGeneration: state.conversationState.windowGeneration,
//                     messages: state.conversationState.messages,
//                     isInitialLoading: false,
//                     isLoadingOlder: true
//                 ))),
//                 .clients(.clientSend(bareJid: ownerBareJid, action: .messages(.getMessages(
//                     dialogId: dialogId,
//                     anchor: anchor,
//                     type: .backward,
//                     limit: Const.msgHistoryPageSize
//                 ))))
//             ])
//
//         case .sendText(let text):
//             guard
//                 let dialogId = state.conversationState.dialogId,
//                 let ownerBareJid = state.conversationState.ownerBareJid
//             else { return .none }
//             return .just(.clients(.clientSend(bareJid: ownerBareJid, action: .messages(.sendMessage(dialogId: dialogId, text: text)))))
//
//         default:
//             return .none
//         }
//     }
//
//     static func processMessagesEvent(state: AppState, bareJid: String, event: another_xmpp_swift.ClientEvent.Messages, env _: AppEnvironment) async -> AsyncStream<AppAction> {
//         guard state.conversationState.ownerBareJid == bareJid else { return .none }
//         switch event {
//         case .messagesFetchedFromDb(let dialogId, let messages, let anchorType):
//             guard state.conversationState.dialogId == dialogId else { return .none }
//             return .just(.conversation(.commitWindow(buildCommit(
//                 state: state.conversationState,
//                 existsMessages: state.conversationState.messages,
//                 fetchedMessages: messages,
//                 anchorType: anchorType
//             ))))
//
//         case .messagesReceivedFromServer(let dialogId, let anchor, let anchorType):
//             guard state.conversationState.dialogId == dialogId else { return .none }
//
//             return .just(.clients(.clientSend(bareJid: bareJid, action: .messages(.getMessages(
//                 dialogId: dialogId,
//                 anchor: anchor,
//                 type: anchorType,
//                 limit: Const.msgHistoryPageSize
//             )))))
//
//         case .messageUpdated(let dialogId, let message):
//             guard state.conversationState.dialogId == dialogId else { return .none }
//             guard state.conversationState.messages.contains(where: { $0.anchor == message.anchor }) else { return .none }
//             let messages = ConversationReducer.merge(
//                 currentMessages: state.conversationState.messages,
//                 incomingMessages: [message],
//                 byMessageUpdate: true
//             )
//
//             return .just(.conversation(.commitWindow(.init(
//                 windowGeneration: state.conversationState.windowGeneration,
//                 messages: messages,
//                 isInitialLoading: state.conversationState.isInitialLoading,
//                 isLoadingOlder: state.conversationState.isLoadingOlder
//             ))))
//         }
//     }
//
//     static func buildCommit(state: ConversationState, existsMessages: [Message], fetchedMessages: [Message], anchorType: MessageAnchorType) -> ConversationState.ConversationPageCommit {
//         let messages = ConversationReducer.merge(
//             currentMessages: existsMessages,
//             incomingMessages: fetchedMessages,
//             byMessageUpdate: false
//         )
//         return .init(
//             windowGeneration: state.windowGeneration,
//             messages: messages,
//             isInitialLoading: false,
//             isLoadingOlder: state.isLoadingOlder && anchorType != .backward
//         )
//     }
//
//     static func merge(currentMessages: [Message], incomingMessages: [Message], byMessageUpdate: Bool) -> [Message] {
//         guard !currentMessages.isEmpty else {
//             return incomingMessages.sorted { $0.anchor < $1.anchor }
//         }
//
//         guard !incomingMessages.isEmpty else { return currentMessages }
//
//         func choosePreferredMessage(currentMessage: Message?, incomingMessage: Message) -> Message {
//             guard let currentMessage else { return incomingMessage }
//             let currentScore = richnessScore(currentMessage)
//             let incomingScore = richnessScore(incomingMessage)
//             if currentScore != incomingScore {
//                 return currentScore < incomingScore ? incomingMessage : currentMessage
//             }
//             return byMessageUpdate ? incomingMessage : currentMessage
//         }
//
//         var mergedByAnchor: [MessageAnchor: Message] = [:]
//         mergedByAnchor.reserveCapacity(currentMessages.count + incomingMessages.count)
//
//         for currentMessage in currentMessages {
//             mergedByAnchor[currentMessage.anchor] = currentMessage
//         }
//
//         for incomingMessage in incomingMessages {
//             mergedByAnchor[incomingMessage.anchor] = choosePreferredMessage(
//                 currentMessage: mergedByAnchor[incomingMessage.anchor],
//                 incomingMessage: incomingMessage
//             )
//         }
//
//         return mergedByAnchor.values.sorted { $0.anchor < $1.anchor }
//     }
//
//     static func richnessScore(_ message: Message) -> Int {
//         (message.body == nil ? 0 : 1)
//             + (message.oobUrl == nil ? 0 : 1)
//             + (message.attachment?.id == nil ? 0 : 4)
//             + (message.attachment?.keys == nil ? 0 : 4)
//             + (message.attachment == nil ? 0 : 6)
//             + (message.encryption == .none ? 0 : 1)
//     }
// }
