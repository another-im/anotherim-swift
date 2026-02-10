import SwiftUI

// MARK: - Loading States

struct ConversationEmptyScreen: View {
    var body: some View {
        ContentUnavailableView {
            Label(L10n.Conversation.Empty.title, systemImage: "eyes")
        } description: {
            Text(L10n.Conversation.Empty.subtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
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

// MARK: - ConversationStates

struct ConversationEncryptionWarningView: View {
    var body: some View {
        HStack {
            Spacer()

            HStack(spacing: UIConstants.defaultSpacing) {
                Image(systemName: "key.slash.fill")
                    .frame(width: 24, height: 24, alignment: .center)

                Text(L10n.Security.EncryptionEnabled.warning)
            }
            .font(.body2semibold)
            .foregroundStyle(Color.Material.Text.primaryButton)

            Spacer()
        }
        .padding(UIConstants.defaultSpacing)
        .background(Color.Rainbow.red800)
    }
}
