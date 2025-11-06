import SwiftUI

struct ConversationFloatingButtonView: View {
    struct Size {
        static let size: CGFloat = 44
        static let padding: CGFloat = 12
    }

    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                
                Image(systemName: "arrow.down")
                    .foregroundStyle(Color.Material.Elements.active)
            }
            .frame(width: Size.size, height: Size.size)
            .shadow(color: .black.opacity(0.2), radius: 4)
        }
    }
}
