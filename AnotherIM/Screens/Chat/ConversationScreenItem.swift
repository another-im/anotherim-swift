// import another_xmpp_swift
// import ChatLayout
// import DifferenceKit
// import Foundation
// import SwiftUI
//
// // MARK: Item - a universal type for using with ChatLayout
// enum ConversationScreenItem: Identifiable, Equatable {
//     case message(ConversationMessageContainerItem)
//     case daySeparator(ConversationDaySeparatorItem)
//
//     var id: String {
//         switch self {
//         case .message(let container):
//             return container.message.id
//
//         case .daySeparator(let item):
//             return item.id
//         }
//     }
//
//     var ts: Int64 {
//         switch self {
//         case .message(let container):
//             return container.message.timestamp
//
//         case .daySeparator(let separator):
//             return separator.ts
//         }
//     }
//
//     var body: some View {
//         content
//     }
//
//     @ViewBuilder
//     private var content: some View {
//         switch self {
//         case .message(let container):
//             ConversationScreenViewMessage(container: container)
//
//         case .daySeparator(let separator):
//             ConversationScreenRowViewDateSeparator(separator: separator)
//         }
//     }
// }
//
// extension ConversationScreenItem: Differentiable {
//     var differenceIdentifier: String {
//         id
//     }
//
//     func isContentEqual(to source: ConversationScreenItem) -> Bool {
//         self == source
//     }
// }
//
// extension ConversationScreenItem: ScrollEngineItemAlignment {
//     var alignment: ChatLayout.ChatItemAlignment {
//         switch self {
//         case .message(let container):
//             return container.message.direction == .outbound ? .trailing : .leading
//
//         case .daySeparator:
//             return .fullWidth
//         }
//     }
// }
//
// // MARK: - Container - wraps message with some additional info
// struct ConversationMessageContainerItem: Equatable {
//     struct Config: Equatable {
//         let senderDisplayName: String
//         let showsSenderName: Bool
//         let showsAvatar: Bool
//         let reservesAvatarSpace: Bool
//     }
//
//     let message: Message
//     let config: Config
// }
//
// // MARK: - Day separator
// struct ConversationDaySeparatorItem: Identifiable, Equatable {
//     private static let formatter: DateFormatter = {
//         let formatter = DateFormatter()
//         formatter.calendar = .current
//         formatter.doesRelativeDateFormatting = true
//         formatter.locale = .current
//         // formatter.dateFormat = "dd.MM.yyyy"
//         formatter.dateStyle = .short
//         formatter.timeStyle = .none
//         return formatter
//     }()
//
//     let id: String
//     let ts: Int64
//     var title: String {
//         let date = Date(timeIntervalSince1970: TimeInterval(ts) / 1000)
//         if Calendar.current.isDateInToday(date) {
//             return L10n.Chat.Date.today
//         }
//         if Calendar.current.isDateInYesterday(date) {
//             return L10n.Chat.Date.yesterday
//         }
//         return ConversationDaySeparatorItem.formatter.string(from: date)
//     }
// }
