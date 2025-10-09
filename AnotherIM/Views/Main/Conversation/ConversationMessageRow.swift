import another_xmpp_swift
import Foundation
import SwiftUI

struct ConversationMessageRow: View {
    let message: Message

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if message.direction == .outbound {
                    Spacer()
                }

                ConversationMessageContainer(message: message)
                    .background(message.direction == .outbound ? Color.Material.Shape.alternate : Color.Material.Shape.white)
                    .clipShape(ConversationMessageBubble(direction: message.direction))

                if message.direction == .inbound {
                    Spacer()
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
            .background(Color.clearTappable)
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
