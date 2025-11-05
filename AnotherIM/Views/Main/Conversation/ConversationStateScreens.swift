import SwiftUI

struct ConversationEmptyScreen: View {
    var body: some View {
        ContentUnavailableView {
            Label(L10n.Conversation.Empty.title, systemImage: "eyes")
        } description: {
            Text(L10n.Conversation.Empty.subtitle)
        }
    }
}

struct ConversationLoadingScreen: View {
    var body: some View {
        VStack {
            Spacer()

            ProgressView()
                .padding(8)
                .background {
                    Circle()
                        .fill(.ultraThinMaterial)
                }

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
