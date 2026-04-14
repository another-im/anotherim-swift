import another_xmpp_swift
import Collections
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router
    @Environment(\.updateSelfSizing) private var updateSelfSizing

    @StateObject private var screenModel = ConversationScreenModel()
    @FocusState private var isInputFocused: Bool
    @State private var inputText = ""
    @State private var showJumpButton: Bool = false

    @FocusState private var inputIsFocused: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TiledView(
                dataSource: screenModel.dataSource,
                scrollPosition: $screenModel.scrollPosition
            ) { item in
                item
            }
            .prependLoader(prependLoader)
            .onTiledScrollGeometryChange { geometry in
                showJumpButton = geometry.pointsFromBottom > 100
                screenModel.scrollPosition.autoScrollsToBottomOnAppend = geometry.pointsFromBottom < 100
            }
            .onTapBackground {
                isInputFocused = false
            }
            .onDragIntoBottomSafeArea {
                isInputFocused = false
            }
            .onChange(of: screenModel.isInitialLoading) { _, isLoading in
                if isLoading {
                    showJumpButton = false
                }
            }
            .task {
                for await state in await appStore.stateStream() {
                    screenModel.apply(state: state.conversationState)
                }
            }
            .skeleton { screenModel.isInitialLoading }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack {
                if showJumpButton {
                    HStack {
                        Spacer()
                        Button {
                            screenModel.scrollPosition.scrollTo(edge: .bottom, animated: true)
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
                ConversationScreenInputBox(isFocused: $inputIsFocused)
                    .padding(.horizontal)
            }
        }
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { toolbarContent }
    }

    private var prependLoader: Loader<AnyView>? {
        .loader(
            perform: {
                screenModel.requestOlder()
            },
            isProcessing: screenModel.isPrependLoading,
            indicator: {
                AnyView(
                    ProgressView()
                        .padding(.vertical, 12)
                )
            }
        )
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
