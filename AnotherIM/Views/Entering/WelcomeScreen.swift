import SwiftUI

struct WelcomeScreen: View {
    @Environment(\.router) var router

    @State private var availability = AccountsState.Availability.noAccounts

    var body: some View {
        ZStack {
            // background
            Color.Material.Background.light
                .ignoresSafeArea()

            if availability == .allDisabled {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "gear")
                            .foregroundStyle(Color.Material.Elements.active)
                            .tappablePadding(.symmetric(10)) {
                                router.showScreen(.push) { _ in
                                    SettingsScreen()
                                        .environment(\.settingsParent, .welcome)
                                        .navigationBarHidden(true)
                                }
                            }
                    }
                    .padding()
                    Spacer()
                }
            }

            // content
            VStack(spacing: 32) {
                // icon
                Image.logo
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120, height: 120)

                // texts
                VStack(spacing: 10) {
                    Text(L10n.Global.name)
                        .font(.head1semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(L10n.Start.subtitle)
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.sub)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                }

                // buttons
                VStack(spacing: 16) {
                    Button {
                        router.showScreen(.push) { _ in
                            LoginScreen()
                                .navigationBarBackButtonHidden(true)
                        }
                    } label: {
                        Text(L10n.Start.Btn.login)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Button {
                        router.showScreen(.push) { _ in
                            RegistrationScreen()
                                .navigationBarBackButtonHidden(true)
                        }
                    } label: {
                        Text(L10n.Start.Btn.register)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
        }
        .task {
            for await state in await appStore.stateStream() {
                availability = state.accounts.accountsAvailability
            }
        }
    }
}
