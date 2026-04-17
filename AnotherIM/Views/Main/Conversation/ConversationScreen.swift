import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router

    @FocusState private var isInputFocused: Bool
    @State private var inputText = ""
    @State private var showJumpButton: Bool = false

    @FocusState private var inputIsFocused: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollEngineListView(items: items, alignment: alignment(for:)) { item in
                // ConversationScreenItemView(item: item)
                item.body
            }
            VStack {
                Spacer()
                if showJumpButton {
                    HStack {
                        Spacer()
                        Button {
                            // Jump to latest here
                        } label: {
                            Image(systemName: "arrow.down")
                                .foregroundStyle(Color.Material.Elements.active)
                                .frame(width: 44, height: 44)
                                .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
                        }
                        .padding(.trailing, UIConstants.defaultPadding)
                        .padding(.bottom, UIConstants.smallPadding)
                        .animation(.easeOut(duration: 0.2), value: showJumpButton)
                    }
                }
            }
        }
        .skeleton {
            // screenModel.isInitialLoading
            false
        }
//        .safeAreaInset(edge: .bottom, spacing: 0) {
//            ConversationScreenInputBox(isFocused: $inputIsFocused)
//                .padding(.horizontal)
//                .padding(.bottom, 8)
//        }
        .gradientBackground()
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { toolbarContent }
    }

    private var items: [ConversationScreenItem] {
        []
    }

    private func alignment(for item: ConversationScreenItem) -> ScrollEngineItemAlignment {
        switch item {
        case .message(let item):
            return .trailing

        case .daySeparator:
            return .fullWidth
        }
    }
}

private extension ConversationScreen {
    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        SharedNavBarButton(placement: .navigation, image: Image(systemName: "chevron.left")) {
            router.dismissScreen()
            Task { await appStore.send(.conversation(.close)) }
        }
    }
}
