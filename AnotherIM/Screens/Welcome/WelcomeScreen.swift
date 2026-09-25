import SwiftfulRouting
import SwiftUI

/// The welcome card of ONE-CLIENT.md §3.1: *Log in with Jabber*, *Link this
/// device*, *Sign in via SSO*, *Create an account*.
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

            ScrollView {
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

                        Text(availability == .allDisabled ? String(localized: .accountsDisabledTitle) : String(localized: .startSubtitle))
                            .font(SharedStyle.Fonts.body2)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.center)

                        if availability == .allDisabled {
                            Text(.accountsDisabledMessage)
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.center)
                        }
                    }

                    VStack(spacing: 16) {
                        Button {
                            router.showScreen(.push) { _ in
                                LoginScreen(
                                    viewModel: LoginViewModel(appEnv: env)
                                )
                            }
                        } label: {
                            Text(String(localized: "Welcome.Btn.loginJabber", defaultValue: "Log in with Jabber"))
                        }
                        .buttonStyle(SecondaryButtonStyle())

                        Button {
                            router.showScreen(.sheet) { _ in
                                DeviceLinkScanSheet(env: env)
                            }
                        } label: {
                            Text(String(localized: "Welcome.Btn.linkDevice", defaultValue: "Link this device"))
                        }
                        .buttonStyle(SecondaryButtonStyle())

                        Button {
                            router.showScreen(.sheet) { _ in
                                SsoSignInSheet(env: env)
                            }
                        } label: {
                            Text(String(localized: "Welcome.Btn.sso", defaultValue: "Sign in via SSO"))
                        }
                        .buttonStyle(SecondaryButtonStyle())

                        Button {
                            router.showScreen(.push) { _ in
                                RegistrationScreen(
                                    viewModel: RegistrationViewModel(appEnv: env)
                                )
                            }
                        } label: {
                            Text(String(localized: "Welcome.Btn.register", defaultValue: "Create an account"))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                .padding(.horizontal, SharedStyle.Padding.default)
                .padding(.top, 80)
                .padding(.bottom, SharedStyle.Padding.default)
            }
        }
        .navigationBarHidden(true)
    }
}
