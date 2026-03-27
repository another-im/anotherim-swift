import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConvScreen2: View {
    @Environment(\.router) var router

    @State var messages: [Message] = []

    var body: some View {
        // Content
        Group {
            Text("TestMe")
            // InfiniteList(items: [InfiniteListItem], edgeInsets: EdgeInsets, onLoadMore: (Edge) async -> Bool, action: Binding<InfiniteViewAction?>, cellContent: (InfiniteListItem) -> View)
        }
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left")
            ) {
                router.dismissScreen()
                Task {
                    await appStore.send(.conversation(.clearCurrent))
                }
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                messages = Array(state.conversation.messages)
            }
        }
    }
}
