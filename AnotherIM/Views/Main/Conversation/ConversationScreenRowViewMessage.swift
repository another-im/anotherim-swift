import another_xmpp_swift
import SwiftUI

struct ConversationScreenRowViewMessage: View {
    let message: Message

    var body: some View {
        HStack {
            Text("message representation here \(message.body ?? "???")")
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background {
            Color.red.opacity(0.3)
        }
        .padding()
    }
}
