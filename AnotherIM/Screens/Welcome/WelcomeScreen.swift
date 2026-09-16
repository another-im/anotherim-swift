import SwiftfulRouting
import SwiftUI

struct WelcomeScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let availability: AccountsAvailability

    var body: some View {
        ZStack {
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()

            if availability == .allDisabled {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            router.showScreen(.push) { _ in
                                SettingsScreen(
                                    viewModel: SettingsViewModel(appEnv: env),
                                    presentation: .welcome
                                )
                            }
                        } label: {
                            Image(systemName: "gear")
                                .font(SharedStyle.Fonts.icon)
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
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
                Image(.logo)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120, height: 120)

                VStack(spacing: 10) {
                    Text(.globalName)
                        .font(SharedStyle.Fonts.head1semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .fixedSize(horizontal: true, vertical: false)

                    Text(.startSubtitle)
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 16) {
                    Button {
                        router.showScreen(.push) { _ in
                            LoginScreen(
                                viewModel: LoginViewModel(appEnv: env)
                            )
                        }
                    } label: {
                        Text(.startBtnLogin)
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button {
                        router.showScreen(.push) { _ in
                            RegistrationScreen(
                                viewModel: RegistrationViewModel(appEnv: env)
                            )
                        }
                    } label: {
                        Text(.startBtnRegister)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal, SharedStyle.Padding.default)
        }
        .navigationBarHidden(true)
    }
}
