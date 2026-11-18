import SwiftUI

struct SharedSectionTitle: View {
    let text: String

    var body: some View {
        HStack(spacing: 0) {
            // Text
            Text(text)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .font(SharedStyle.Fonts.subheadline)
                .padding(.leading, SharedStyle.Space.x16)
                .padding(.top, SharedStyle.Space.x16)
            Spacer()
        }
        .listRowInsets(.zero)
        .listRowSeparator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SharedStyle.Colors.Background.light)
    }
}
