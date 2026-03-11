import SwiftUI
import another_xmpp_swift

extension View {
    func conversationOnLoading(
        _ didInitialRender: Bool
    ) -> some View {
        modifier(
            ConversationLoadingModifier(
                didInitialRender: didInitialRender
            )
        )
    }
}

private struct ConversationLoadingModifier: ViewModifier {
    var didInitialRender: Bool

    func body(content: Content) -> some View {
        content
            .opacity(didInitialRender ? 1 : 0)
            .overlay {
                if !didInitialRender {
                    ConversationSkeletonView()
                        .transition(.opacity)
                }
            }
            .animation(.smooth, value: didInitialRender)
    }
}

private struct ConversationSkeletonView: View {
    private var bubbleShape: some Shape {
        ConversationMessageBubble(
            direction: .inbound,
            position: .single
        )
    }

    var body: some View {
        VStack(spacing: UIConstants.smallSpacing) {
            Group {
                ForEach(0..<6, id: \.self) { _ in
                    bubbleView()
                }
            }
        }
        .padding(UIConstants.smallPadding)
        .skeleton { true }
    }

    @ViewBuilder
    private func bubbleView() -> some View {
        HStack {
            Rectangle()
                .fill(.regularMaterial)
                .clipShape(bubbleShape)
                .frame(width: CGFloat.random(in: 180...320), height: CGFloat.random(in: 80...140))

            Spacer()
        }
    }
}
