import SwiftUI

struct SharedUnreadBadge: View {
    let count: UInt64

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(SharedStyle.Colors.Elements.activeFill, in: Capsule())
            .accessibilityLabel(String(count))
    }

    private var text: String {
        count > 99 ? "99+" : String(count)
    }
}
