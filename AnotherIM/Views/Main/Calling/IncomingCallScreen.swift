import SwiftUI

struct IncomingCallScreen: View {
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

                HStack {
                    SharedIconCircleButton(
                        icon: Image(systemName: "phone.down.fill"),
                        iconColor: Color.Material.Text.primaryButton,
                        backgroundColor: Color.Rainbow.red800
                    ) {
                        router.dismissModal()
                    }

                    Spacer()

                    SharedIconCircleButton(
                        icon: Image(systemName: "phone.fill"),
                        iconColor: Color.Material.Text.primaryButton,
                        backgroundColor: Color.Rainbow.greenLight800
                    ) {
                        router.showScreen(.push) { _ in
                            ActiveCallScreen(type: type)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
            }
            .padding(UIConstants.defaultPadding)
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden)
    }
}
