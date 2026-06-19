import another_xmpp
import Foundation
import SwiftUI

// import Collections

struct ChatScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // ScrollEngineListView(
            //     items: model.items,
            //     cellContent: { item in item.body },
            //     isLoadingOlder: model.isLoadingOlder,
            //     scrollCommand: scrollCommand,
            //     scrollCommandToken: scrollCommandToken,
            //     onReachedTop: {
            //         model.loadOlder()
            //     },
            //     onIsAtBottomChanged: { isAtBottom in
            //         let shouldShowJumpButton = !isAtBottom
            //         DispatchQueue.main.async {
            //             guard showJumpButton != shouldShowJumpButton else { return }
            //             withAnimation(.easeOut(duration: 0.2)) {
            //                 showJumpButton = shouldShowJumpButton
            //             }
            //         }
            //     }
            // )
            // VStack {
            //     Spacer()
            //     if showJumpButton {
            //         HStack {
            //             Spacer()
            //             Button {
            //                 scrollCommand = .scrollToBottom(animated: true)
            //                 scrollCommandToken &+= 1
            //             } label: {
            //                 Image(systemName: "arrow.down")
            //                     .foregroundStyle(Color.Material.Elements.active)
            //                     .frame(width: 44, height: 44)
            //                     .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
            //             }
            //             .padding(.trailing, UIConstants.defaultPadding)
            //             .padding(.bottom, UIConstants.smallPadding)
            //             .animation(.easeOut(duration: 0.2), value: showJumpButton)
            //         }
            //     }
            // }
        }
        .task {
            await viewModel.start()
        }
        // .task {
        //     for await state in await appStore.stateStream() {
        //         model.rebuild(
        //             state.conversationState.messages,
        //             state.conversationState.isLoadingOlder
        //         )
        //         model.updInfo(state.conversationState)
        //     }
        // }
        .skeleton {
            // model.is
            false
        }
        // .safeAreaInset(edge: .bottom, spacing: 0) {
        //     ConversationScreenInputBox(isFocused: $inputIsFocused)
        //         .padding(.horizontal)
        //         .padding(.bottom, 8)
        // }
        .gradientBackground()
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        // .toolbar { toolbarContent }
    }
}

//
// struct ConversationScreen: View {
//     @Environment(\.router) var router
//     @StateObject private var model: ConversationScreenModel = .init()
//
//     @FocusState private var isInputFocused: Bool
//     @State private var inputText = ""
//
//     @State private var showJumpButton: Bool = false
//     @State private var scrollCommand: ScrollEngineScrollCommand<ConversationScreenItem.ID> = .none
//     @State private var scrollCommandToken: UInt64 = 0
//
//     @FocusState private var inputIsFocused: Bool
//
//     var body: some View {
//         ZStack(alignment: .bottomTrailing) {
//             ScrollEngineListView(
//                 items: model.items,
//                 cellContent: { item in item.body },
//                 isLoadingOlder: model.isLoadingOlder,
//                 scrollCommand: scrollCommand,
//                 scrollCommandToken: scrollCommandToken,
//                 onReachedTop: {
//                     model.loadOlder()
//                 },
//                 onIsAtBottomChanged: { isAtBottom in
//                     let shouldShowJumpButton = !isAtBottom
//                     DispatchQueue.main.async {
//                         guard showJumpButton != shouldShowJumpButton else { return }
//                         withAnimation(.easeOut(duration: 0.2)) {
//                             showJumpButton = shouldShowJumpButton
//                         }
//                     }
//                 }
//             )
//             VStack {
//                 Spacer()
//                 if showJumpButton {
//                     HStack {
//                         Spacer()
//                         Button {
//                             scrollCommand = .scrollToBottom(animated: true)
//                             scrollCommandToken &+= 1
//                         } label: {
//                             Image(systemName: "arrow.down")
//                                 .foregroundStyle(Color.Material.Elements.active)
//                                 .frame(width: 44, height: 44)
//                                 .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
//                         }
//                         .padding(.trailing, UIConstants.defaultPadding)
//                         .padding(.bottom, UIConstants.smallPadding)
//                         .animation(.easeOut(duration: 0.2), value: showJumpButton)
//                     }
//                 }
//             }
//         }
//         .task {
//             for await state in await appStore.stateStream() {
//                 model.rebuild(
//                     state.conversationState.messages,
//                     state.conversationState.isLoadingOlder
//                 )
//                 model.updInfo(state.conversationState)
//             }
//         }
//         .skeleton {
//             // model.is
//             false
//         }
//         .safeAreaInset(edge: .bottom, spacing: 0) {
//             ConversationScreenInputBox(isFocused: $inputIsFocused)
//                 .padding(.horizontal)
//                 .padding(.bottom, 8)
//         }
//         .gradientBackground()
//         .navigationBarBackButtonHidden()
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
//         .toolbarBackground(.visible, for: .navigationBar)
//         .toolbar { toolbarContent }
//     }
// }
//
// private extension ConversationScreen {
//     @ToolbarContentBuilder
//     var toolbarContent: some ToolbarContent {
//         SharedNavBarButton(placement: .navigation, image: Image(systemName: "chevron.left")) {
//             router.dismissScreen()
//             Task { await appStore.send(.conversation(.close)) }
//         }
//
//         ToolbarItem(placement: .principal) {
//             VStack(spacing: 2) {
//                 Text(model.participant)
//                     .font(.title2semibold)
//                     .foregroundStyle(Color.Material.Text.main)
//                     .lineLimit(1)
//
//                 Text(model.convStatus)
//                     .font(.body3)
//                     .foregroundStyle(Color.Material.Text.sub)
//             }
//             .onTapGesture(perform: showConversationSettings)
//         }
//
//         SharedToolbarAvatarView(iconType: .charCircle(model.participant)) {
//             hideKeyboard()
//             showConversationSettings()
//         }
//     }
//
//     func showConversationSettings() {
//         // TODO: fix for groups!
//         // router.showScreen(.push) { _ in
//         //     if let conversation, conversation.type == .group, let currentUserJid {
//         //         GroupSettingsScreen(currentUserJid: currentUserJid, roomJid: conversation.id)
//         //     } else {
//         //         ConversationSettingsScreen()
//         //     }
//         // }
//
//         router.showScreen(.push) { _ in
//             ConversationSettingsScreen()
//         }
//     }
//
//     func hideKeyboard() {
//         UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
//     }
// }
