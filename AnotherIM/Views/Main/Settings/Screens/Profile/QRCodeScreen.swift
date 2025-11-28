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
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left"),
            ) {
                router.dismissScreen()
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}
