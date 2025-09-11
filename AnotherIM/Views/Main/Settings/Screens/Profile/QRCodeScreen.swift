import SwiftUI

struct QRCodeScreen: View {
    @Environment(\.router) var router

    var body: some View {
        VStack {
            Text("not implemented")
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Profile.Nickname.qr)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: { router.dismissScreen() }
                )
            }
        }
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}
