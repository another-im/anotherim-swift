import Foundation
import SwiftUI

struct ChatScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel

    @State private var inputHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var showJumpButton: Bool = false

    @FocusState private var isInputFocused: Bool
    @State private var inputText = ""

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollEngineListView(
                items: viewModel.items,
                cellContent: { item in item.body },
                isLoadingOlder: viewModel.isLoadingOlder,
                scrollCommand: scrollCommand,
                scrollCommandToken: scrollCommandToken,
                onReachedTop: {
                    viewModel.loadOlder()
                },
                onIsAtBottomChanged: { isAtBottom in
                    let shouldShowJumpButton = !isAtBottom
                    DispatchQueue.main.async {
                        guard showJumpButton != shouldShowJumpButton else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            showJumpButton = shouldShowJumpButton
                        }
                    }
                }
            )
        }
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatScreenInputBox(isFocused: $isInputFocused) { text in
                viewModel.sendText(text)
            }
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.vertical, UIConstants.Padding.small)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { newHeight in
                inputHeight = newHeight
            }
        }
        .gradientBackground()
        .sharedTopBar(
            title: "BUBUB",
            subtitle: "fofo",
            background: .material(.ultraThinMaterial),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    // var body: some View {
    //     ZStack(alignment: .bottomTrailing) {
    //         ScrollEngineListView(
    //             items: viewModel.items,
    //             cellContent: { item in item.body },
    //             isLoadingOlder: viewModel.isLoadingOlder,
    //             scrollCommand: scrollCommand,
    //             scrollCommandToken: scrollCommandToken,
    //             onReachedTop: {
    //                 viewModel.loadOlder()
    //             },
    //             onIsAtBottomChanged: { isAtBottom in
    //                 let shouldShowJumpButton = !isAtBottom
    //                 DispatchQueue.main.async {
    //                     guard showJumpButton != shouldShowJumpButton else { return }
    //                     withAnimation(.easeOut(duration: 0.2)) {
    //                         showJumpButton = shouldShowJumpButton
    //                     }
    //                 }
    //             }
    //         )
    //         VStack {
    //             Spacer()
    //             if showJumpButton {
    //                 HStack {
    //                     Spacer()
    //                     Button {
    //                         scrollCommand = .scrollToBottom(animated: true)
    //                         scrollCommandToken &+= 1
    //                     } label: {
    //                         Image(systemName: "arrow.down")
    //                             .foregroundStyle(Color.Material.Elements.active)
    //                             .frame(width: 44, height: 44)
    //                             .materialBackground(cornerRadius: UIConstants.CornerRadius.big)
    //                     }
    //                     .padding(.trailing, UIConstants.Padding.default)
    //                     .padding(.bottom, UIConstants.Padding.small)
    //                     .animation(.easeOut(duration: 0.2), value: showJumpButton)
    //                 }
    //             }
    //         }
    //     }
    //     .task {
    //         await viewModel.start()
    //     }
    //     .safeAreaInset(edge: .bottom, spacing: 0) {
    //         ChatScreenInputBox(isFocused: $isInputFocused) { text in
    //             viewModel.sendText(text)
    //         }
    //         .padding(.horizontal, UIConstants.Padding.default)
    //         .padding(.vertical, UIConstants.Padding.small)
    //     }
    //     .gradientBackground()
    //     .sharedTopBar(
    //         title: "BUBUB",
    //         subtitle: "fofo",
    //         background: .material(.ultraThinMaterial),
    //         leading: {
    //             SharedTopBarButton(
    //                 image: Image(systemName: "chevron.left"),
    //                 action: {
    //                     router.dismissScreen()
    //                 }
    //             )
    //         }
    //     )
    //     // .navigationBarBackButtonHidden()
    //     // .navigationBarTitleDisplayMode(.inline)
    //     // .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
    //     // .toolbarBackground(.visible, for: .navigationBar)
    //     // .toolbar { toolbarContent }
    // }
}

// private extension ChatScreen {
//     @ToolbarContentBuilder
//     var toolbarContent: some ToolbarContent {
//         SharedNavBarButton(placement: .navigation, image: Image(systemName: "chevron.left")) {
//             viewModel.stop()
//             router.dismissScreen()
//         }
//
//         ToolbarItem(placement: .principal) {
//             VStack(spacing: 2) {
//                 // Text(model.participant)
//                 //     .font(.title2semibold)
//                 //     .foregroundStyle(Color.Material.Text.main)
//                 //     .lineLimit(1)
//                 //
//                 // Text(model.convStatus)
//                 //     .font(.body3)
//                 //     .foregroundStyle(Color.Material.Text.sub)
//             }
//             .onTapGesture(perform: showConversationSettings)
//         }
//
//         // SharedToolbarAvatarView(iconType: .charCircle(model.participant)) {
//         //     hideKeyboard()
//         //     showConversationSettings()
//         // }
//     }
//
//     func showConversationSettings() {
//         // Group settings are not wired yet.
//         // router.showScreen(.push) { _ in
//         //     if let conversation, conversation.type == .group, let currentUserJid {
//         //         GroupSettingsScreen(currentUserJid: currentUserJid, roomJid: conversation.id)
//         //     } else {
//         //         ConversationSettingsScreen()
//         //     }
//         // }
//         //
//         // router.showScreen(.push) { _ in
//         //     ConversationSettingsScreen()
//         // }
//     }
//
//     func hideKeyboard() {
//         UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
//     }
// }
