import SwiftfulRouting
import SwiftUI

/// The welcome card of ONE-CLIENT.md §3.1: *Log in with Jabber*, *Link this
/// device*, *Sign in via SSO*, *Create an account*.
struct WelcomeScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let availability: AccountsAvailability

    @State private var enabling: BareJID?

    var body: some View {
        ZStack {
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 32) {
                    Image(.logo)
                        .resizable()
                        .scaledToFit()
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

                    disabledAccounts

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
        // Over the scroll view, which fills the screen: under it, the gear
        // never got a tap.
        .overlay(alignment: .topTrailing) {
            if availability == .allDisabled {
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
                .padding()
            }
        }
        .navigationBarHidden(true)
    }

    /// The accounts this install has, all of them turned off: each one is
    /// turned back on from here. Signing in again is refused for an account
    /// already here, so this is the way back that needs no Settings.
    @ViewBuilder
    private var disabledAccounts: some View {
        if availability == .allDisabled {
            VStack(spacing: 16) {
                ForEach(env.accounts.filter { !$0.enabled }) { account in
                    Button {
                        enabling = account.bareJID
                        Task {
                            try? await env.setAccountEnabled(true, for: account.bareJID)
                            enabling = nil
                        }
                    } label: {
                        Text(String(localized: "Welcome.Btn.enableAccount", defaultValue: "Turn on \(account.bareJID.rawValue)"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(enabling != nil)
                }
            }
        }
    }
}
