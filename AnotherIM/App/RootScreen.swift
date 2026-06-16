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
    @EnvironmentObject private var services: AppServices

    var body: some View {
        switch services.rootState {
        case .loading:
            StartScreen()

        case .setupPin:
            PinCodeScreen(
                viewModel: PinCodeViewModel(
                    mode: .setup,
                    services: services
                )
            )

        case .locked:
            PinCodeScreen(
                viewModel: PinCodeViewModel(
                    mode: .unlock,
                    services: services
                )
            )

        case let .welcome(availability):
            RouterView { _ in
                WelcomeScreen(availability: availability)
            }

        case .main:
            RouterView { _ in
                MainTabScreen()
            }

        case let .failed(reason):
            VStack(spacing: 16) {
                Text("Startup failed")
                    .font(.headline)
                Text(reason)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    Task {
                        await services.bootstrap()
                    }
                }
            }
            .padding()
        }
    }
}
