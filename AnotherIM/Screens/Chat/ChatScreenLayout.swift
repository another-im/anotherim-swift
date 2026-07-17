// import another_xmpp
// import SwiftUI
//
// enum ChatScreenLayout {
//     private enum GroupPosition {
//         case single
//         case middle
//         case first
//         case last
//     }
//
//     private static let calendar = Calendar.autoupdatingCurrent
//
//     static func buildItems(_ messages: [Message]) -> [ChatScreenItem] {
//         guard !messages.isEmpty else { return [] }
//
//         var items: [ChatScreenItem] = []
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
//             let isGroupChat = true // For testing: avatars are always visible, including 1-to-1 chats
//             let isOwn = current.direction == .outgoing
//
//             items.append(.message(
//                 ChatMessageContainerItem(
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
//     private static func needsDaySeparator(previous: Message?, current: Message) -> Bool {
//         guard let previous else { return true }
//         return dayKey(for: previous.timestamp) != dayKey(for: current.timestamp)
//     }
//
//     private static func makeDaySeparator(for msg: Message) -> ChatDaySeparatorItem {
//         let dayKey = dayKey(for: msg.timestamp)
//         return ChatDaySeparatorItem(
//             id: "day-\(dayKey)",
//             ts: startOfDay(for: msg.timestamp)
//         )
//     }
//
//     private static func dayKey(for dt: Date) -> String {
//         let components = calendar.dateComponents([.year, .month, .day], from: dt)
//         let year = components.year ?? 0
//         let month = components.month ?? 0
//         let day = components.day ?? 0
//         return String(format: "%04d-%02d-%02d", year, month, day)
//     }
//
//     private static func startOfDay(for dt: Date) -> Int64 {
//         let dayStart = calendar.startOfDay(for: dt)
//         return Int64(dayStart.timeIntervalSince1970 * 1000)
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
//             lhs: lhs.timestamp,
//             rhs: rhs.timestamp,
//             calendar: calendar
//         )
//     }
//
//     private static func isSameDay(lhs: Date, rhs: Date, calendar: Calendar) -> Bool {
//         calendar.isDate(lhs, inSameDayAs: rhs)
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
