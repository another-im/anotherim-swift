import SwiftUI

struct SharedSectionTitle: View {
    let text: String

    var body: some View {
        HStack(spacing: 0) {
            // Text
            Text(text)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .font(SharedStyle.Fonts.body3)
                .padding(.leading, 16)
                .padding(.top, 16)
            Spacer()
        }
        .listRowInsets(.zero)
        .listRowSeparator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SharedStyle.Colors.Background.light)
    }
}
