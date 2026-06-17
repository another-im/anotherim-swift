import SwiftfulRouting
import SwiftUI

enum AccountAvailability: Equatable {
    case noAccounts
    case allDisabled
    case someEnabled
}

enum RootState: Equatable {
    case loading
    case setupPin
    case locked
    case welcome(AccountAvailability)
    case main
    case failed(String)
}

struct RootScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        switch env.rootState {
        case .loading:
            StartScreen()

        case .setupPin:
            StartScreen()
            // PinCodeScreen(
            //     viewModel: PinCodeViewModel(
            //         mode: .setup,
            //         services: services
            //     )
            // )

        case .locked:
            StartScreen()
            // PinCodeScreen(
            //     viewModel: PinCodeViewModel(
            //         mode: .unlock,
            //         services: services
            //     )
            // )

        case let .welcome(availability):
            StartScreen()
            // RouterView { _ in
            //     WelcomeScreen(availability: availability)
            // }

        case .main:
            StartScreen()
            // RouterView { _ in
            //     MainTabScreen()
            // }

        case let .failed(reason):
            VStack(spacing: 16) {
                Text(L10n.Global.startupError)
                    .font(.headline)
                Text(reason)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button(L10n.Global.retry) {
                    Task {
                        await env.bootstrap()
                    }
                }
            }
            .padding()
        }
    }
}
