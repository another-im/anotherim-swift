import SwiftUI

/// The brand alone while the backend boots and the store is read, as
/// anotherim-js's welcome draws its `boot` phase (`views/welcome.ts`): the
/// logo and "another.im" under it.
struct StartScreen: View {
    @ScaledMetric(relativeTo: .largeTitle) private var logoSize: CGFloat = 112

    var body: some View {
        VStack(spacing: SharedStyle.Space.x20) {
            Image(.logo)
                .resizable()
                .scaledToFit()
                .frame(width: min(logoSize, 160), height: min(logoSize, 160))
                .accessibilityHidden(true)
            Text(verbatim: "another.im")
                .font(SharedStyle.Fonts.largeTitle.bold())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}
