import SwiftfulRouting
import SwiftUI

enum RootState: Equatable {
    case loading
    case setupPin
    case locked
    case welcome(AccountsAvailability)
    case main
    case failed(String)
}

struct RootScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        content
    }

    @ViewBuilder
    private var content: some View {
        switch env.rootState {
        case .loading:
            StartScreen()

        case .setupPin:
            StartScreen()
            // PinCodeScreen(viewModel: PinCodeViewModel(mode: .setup, env: env))

        case .locked:
            StartScreen()
            // PinCodeScreen(viewModel: PinCodeViewModel(mode: .unlock, env: env))

        case .welcome(let availability):
            StartScreen()
            // RouterView { _ in
            //     WelcomeScreen(availability: availability)
            // }

        case .main:
            StartScreen()
            // RouterView { _ in
            //     MainTabScreen()
            // }

        case .failed(let reason):
            StartScreen()
            // VStack(spacing: 16) {
            //     Text(L10n.Global.startupError)
            //         .font(.headline)
            //     Text(reason)
            //         .font(.footnote)
            //         .multilineTextAlignment(.center)
            //     Button(L10n.Global.retry) {
            //         Task {
            //             await env.retryBootstrap()
            //         }
            //     }
            // }
            // .padding()
        }
    }
}

// TODO: Restore after Jingle integration in another-xmpp-c.
// private struct CallOverlay: View {
//     @ObservedObject var calls: CallsModel
//
//     var body: some View {
//         if let call = calls.activeCall {
//             CallScreen(call: call, calls: calls)
//                 .id(call.id)
//                 .transition(.opacity)
//                 .zIndex(1000)
//         }
//     }
// }
