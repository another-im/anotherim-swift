import SwiftUI
import another_xmpp_swift

struct ConversationAttachmentsScreen: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?

    private let items: [SharedTopBarItem] = [
        .init(
            iconName: "photo.on.rectangle.angled",
            title: L10n.Conversation.Attachments.Options.media,
            content: { ConversationMediaView() }
        ),
        .init(
            iconName: "folder",
            title: L10n.Conversation.Attachments.Options.files,
            content: { ConversationFilesView() }
        )
    ]

    var body: some View {
        VStack {
            SharedTopTabsContainer(items: items)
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
                    Text(L10n.Conversation.Attachments.header)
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

private struct ConversationMediaView: View {
    private let columns = Array(repeating: GridItem(.adaptive(minimum: 80), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(0 ..< 30, id: \.self) { _ in
                    Color.Material.Shape.separator
                        .aspectRatio(1, contentMode: .fill)
                        .overlay(
                            Image(systemName: "photo")
                                .resizable()
                                .scaledToFill()
                        )
                        .clipped()
                }
            }
            .padding(.bottom, UIConstants.defaultPadding)
        }
    }
}

private struct ConversationFilesView: View {
    var body: some View {
        List {
            ForEach(0 ..< 10, id: \.self) { _ in
                HStack(spacing: UIConstants.defaultSpacing) {
                    Image(systemName: "document.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.Material.Shape.separator)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("file.png")
                            .font(.body2semibold)
                            .foregroundStyle(Color.Material.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text("13 MB")
                            .font(.body2)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}
