// import SwiftUI
//
// enum ConversationListTab: String, CaseIterable, Identifiable {
//     case chats
//     case invites
//
//     var id: String { rawValue }
//
//     var title: String {
//         switch self {
//         case .chats: L10n.ChatList.Tab.chats
//         case .invites: L10n.ChatList.Tab.invites
//         }
//     }
// }
//
// struct ConversationListHeaderView: View {
//     @Binding var selectedTab: ConversationListTab
//
//     private let items: [ConversationListTab] = ConversationListTab.allCases
//
//     var body: some View {
//         HStack(spacing: 0) {
//             ForEach(items) { item in
//                 Button {
//                     withAnimation(.spring()) {
//                         selectedTab = item
//                     }
//                 } label: {
//                     HStack(spacing: UIConstants.mediumSpacing) {
//                         Text(item.title)
//                             .font(.body3)
//                             .foregroundStyle(selectedTab == item ? Color.Material.Text.main : .Material.Elements.inactive)
//
//                         if item == .invites {
//                             Circle()
//                                 .fill(Color.Rainbow.red500)
//                                 .frame(width: 16)
//                         }
//                     }
//                     .frame(maxWidth: .infinity)
//                     .padding(.vertical, UIConstants.smallPadding)
//                     .padding(.horizontal, UIConstants.defaultPadding)
//                     .background {
//                         if selectedTab == item {
//                             Capsule()
//                                 .fill(Color.Material.Background.light)
//                         }
//                     }
//                     .padding(4)
//                     .sensoryFeedback(.selection, trigger: selectedTab)
//                 }
//             }
//         }
//         .materialBackground()
//     }
// }
