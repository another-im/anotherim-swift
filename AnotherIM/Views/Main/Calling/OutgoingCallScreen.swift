import SwiftUI

struct OutgoingCallScreen: View {
    @Environment(\.router) var router

    let type: CallType

    var body: some View {
        ZStack {
            // Blur background
            Color.clear
                .background(.ultraThinMaterial)
                .ignoresSafeArea()
            
            VStack {
                Spacer()

                CallUserView(
                    username: "username",
                    icon: type.icon,
                    title: type.outgoingTitle
                )

                Spacer()

                SharedIconCircleButton(
                    icon: Image(systemName: "phone.down.fill"),
                    iconColor: Color.Material.Text.primaryButton,
                    backgroundColor: Color.Rainbow.red800
                ) {
                    router.dismissModal()
                }
                .padding(.bottom, 40)
            }
            .padding(UIConstants.defaultPadding)
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden)
    }
}
