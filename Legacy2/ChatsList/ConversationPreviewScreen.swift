// import another_xmpp_swift
// import Collections
// import Combine
// import Foundation
// import SwiftUI
//
// struct ConversationPreviewScreen: View {
//     @Environment(\.router) var router
//
//     @State private var conversation: Conversation?
//     //@State private var loadingState: ConversationState.LoadingState = .idle
//     @State private var messages: OrderedSet<Message> = []
//
//     var body: some View {
//         VStack(spacing: 0) {
//             Group {
//                 ZStack {
//                     VStack(spacing: 2) {
//                         Text(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
//                             .font(.title2semibold)
//                             .foregroundStyle(Color.Material.Text.main)
//                             .lineLimit(1)
//
//                         Text(L10n.Chat.Status.LastSeen.recently)
//                             .font(.body3)
//                             .foregroundStyle(Color.Material.Text.sub)
//                     }
//
//                     HStack {
//                         Spacer()
//
//                         SharedAvatarView(
//                             iconType: .charCircle(conversation?.participantJid ?? ""),
//                             iconSize: .small
//                         )
//                     }
//                 }
//                 .padding(.horizontal, UIConstants.defaultPadding)
//                 .padding(.vertical, UIConstants.mediumPadding)
//                 .background(Material.ultraThin)
//
//                 Divider()
//             }
//             .zIndex(100)
//
//             // Msg list
//             ConversationScreen()
// //            Group {
// //                switch loadingState {
// //                case .idle:
// //                    EmptyView()
// //
// //                case .empty:
// //                    // ConversationEmptyScreen()
// //                    EmptyView()
// //
// //                default:
// //                    ConversationScreen()
// //                }
// //            }
//         }
//         .gradientBackground()
//         .task {
//             for await state in await appStore.stateStream() {
// //                guard let convState = state.conversationState else { continue }
// //                conversation = convState.current
// //                loadingState = convState.loadingState
// //                messages = convState.messages
//             }
//         }
//         .onDisappear {
//             Task {
//                 //await appStore.send(.conversation(.clearCurrent))
//             }
//         }
//     }
// }
