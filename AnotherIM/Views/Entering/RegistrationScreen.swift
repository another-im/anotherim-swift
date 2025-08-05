import SwiftUI

struct RegistrationScreen: View {
    @Environment(\.router) var router

    public var body: some View {
        ZStack {
            Color.Material.Background.light
            Button {
                router.dismissScreen()
            } label: {
                VStack {
                    Text("Not yet implemented")
                    Text(L10n.Global.back)
                }
            }
        }
        .ignoresSafeArea()
    }
}
