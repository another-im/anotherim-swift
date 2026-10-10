import SwiftUI

/// The first screen without an account: the sign-in form itself, with the
/// other ways in of ONE-CLIENT.md §3.1 (*Link this device*, *Sign in via
/// SSO*, *Create an account*) as quiet buttons under it (LoginScreen's
/// `.welcome`), as anotherim-js's welcome card puts its sign-in first.
struct WelcomeScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    let availability: AccountsAvailability

    var body: some View {
        LoginScreen(
            viewModel: LoginViewModel(appEnv: env),
            presentation: .welcome(availability)
        )
    }
}
