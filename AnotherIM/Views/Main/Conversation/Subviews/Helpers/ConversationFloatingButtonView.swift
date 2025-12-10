import SwiftUI

struct ConversationFloatingButtonView: View {
    struct Size {
        static let size: CGFloat = 44
    }

    @Binding var needScrollToBottom: (() -> Void)?

    var body: some View {
        if let needScrollToBottom {
            Button {
                needScrollToBottom()
            } label: {
                Image(systemName: "arrow.down")
                .foregroundStyle(Color.Material.Elements.active)
                .frame(width: Size.size, height: Size.size)
                .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
            }
        }
    }
}
