import SwiftUI
import another_xmpp_swift

struct ConversationResourcesScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?

    var body: some View {
        Form {
            Group {
                ForEach(0 ..< 2, id: \.self) { _ in
                    Section {
                        SharedInfoRow(
                            title: L10n.Conversation.Security.Resources.Fields.resource,
                            value: "another.im"
                        )

                        SharedInfoRow(
                            title: L10n.Conversation.Security.Resources.Fields.clientName,
                            value: "another.im"
                        )

                        SharedInfoRow(
                            title: L10n.Conversation.Security.Resources.Fields.clientVersion,
                            value: "1.0.0"
                        )

                        SharedInfoRow(
                            title: L10n.Conversation.Security.Resources.Fields.os,
                            value: "iOS 18"
                        )

                        SharedInfoRow(
                            title: L10n.Conversation.Security.Resources.Fields.lastInteraction,
                            value: "25.9.2025, 12:39"
                        )
                    }
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color.Material.Background.light)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .navigation) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: { router.dismissScreen() }
                )
            }

            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(L10n.Conversation.Security.Resources.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)

                    Text(conversation?.participantJid ?? "")
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
            }
        }
    }
}
