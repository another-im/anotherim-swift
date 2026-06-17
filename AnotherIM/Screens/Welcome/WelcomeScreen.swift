import SwiftfulRouting
import SwiftUI

struct WelcomeScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let availability: AccountAvailability

    @State private var showsDisabledAccountsAlert = false

    var body: some View {
        ZStack {
            Color.Material.Background.light
                .ignoresSafeArea()

            if availability == .allDisabled {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            showsDisabledAccountsAlert = true
                        } label: {
                            Image(systemName: "gear")
                                .font(.icon)
                                .foregroundStyle(Color.Material.Elements.active)
                                .padding(10)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding()
                    Spacer()
                }
            }

            VStack(spacing: 32) {
                Image.logo
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120, height: 120)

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

                VStack(spacing: 16) {
                    Button {
                        router.showScreen(.push) { _ in
                            Text("LoginScreen here")
                            // LoginScreen(
                            //     viewModel: LoginViewModel(services: services)
                            // )
                        }
                    } label: {
                        Text(L10n.Start.Btn.login)
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button {
                        router.showScreen(.push) { _ in
                            Text("RegistrationScreen here")
                            // RegistrationScreen(
                            //     viewModel: RegistrationViewModel(services: services)
                            // )
                        }
                    } label: {
                        Text(L10n.Start.Btn.register)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
        }
        .navigationBarHidden(true)
        .alert(
            L10n.Accounts.Disabled.title,
            isPresented: $showsDisabledAccountsAlert
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(L10n.Accounts.Disabled.message)
        }
    }
}
