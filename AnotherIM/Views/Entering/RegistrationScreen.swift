import SwiftUI

struct RegistrationScreen: View {
    @Environment(\.router) var router

    public var body: some View {
        VStack {
            Button {
                router.dismissScreen()
            } label: {
                VStack {
                    Text("Not yet implemented")
                    Text(L10n.Global.back)
                }
            }
        }
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
    }
}
