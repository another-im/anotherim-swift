import another_xmpp_swift
import Foundation
import SwiftUI

struct ConversationMessageRow: View {
    let message: Message
    @State private var offset: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if message.direction == .outbound {
                    Spacer()
                }

                ConversationMessageContainer(message: message)
                    .background(message.direction == .outbound ? Color.Material.Shape.alternate : Color.Material.Shape.white)
                    .clipShape(ConversationMessageBubble(direction: message.direction))
                    .containerRelativeFrame(.horizontal, count: 10, span: 8, spacing: 0, alignment: message.direction == .outbound ? .trailing : .leading)

                if message.direction == .inbound {
                    Spacer()
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, UIConstants.defaultPadding)
            .background(Color.clearTappable)
            .offset(offset)
            .gesture(
                DragGesture(minimumDistance: 30, coordinateSpace: .local)
                    .onChanged { value in
                        var width = value.translation.width
                        width = width > 0 ? 0 : width
                        offset = CGSize(width: width, height: 0)
                    }
                    .onEnded { value in
                        let targetWidth: CGFloat = -90
                        withAnimation(.easeOut(duration: 0.1)) {
                            if value.translation.width <= targetWidth {
                                Vibration.success.vibrate()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                                    withAnimation(.easeOut(duration: 0.1)) {
                                        offset = .zero
                                    }
                                }
                            } else {
                                offset = .zero
                            }
                        }
                        if value.translation.width <= targetWidth {
                            Task {
                                try? await Task.sleep(nanoseconds: 2_000_000)
                                // await store.dispatch(action: .conversationAction(.setReplyText(message.body)))
                            }
                        }
                    }
            )
        }
        .listRowInsets(.zero)
        .listRowSeparator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Material.Background.light)
        .onTapGesture {
            uiLogger.log("message.tap", .debug, "Selected message", ["msg": "\(message)"], nil)
        }
    }
}

struct ConversationMessageBubble: Shape {
    let direction: Message.Direction

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: direction == .outbound ? [.topRight, .topLeft, .bottomLeft] : [.topRight, .topLeft, .bottomRight],
            cornerRadii: CGSize(width: 16, height: 16)
        )
        return Path(path.cgPath)
    }
}
