import SwiftfulRouting
import SwiftUI
import UIKit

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
        ZStack {
            content
            if let calls = env.calls {
                CallOverlay(calls: calls)
            }
        }
        .sheet(item: certificateDecisionBinding) { request in
            CertificateApprovalSheet(
                challenge: request.challenge,
                approve: {
                    Task {
                        await env.resolveCurrentCertificateDecision(approved: true)
                    }
                },
                reject: {
                    Task {
                        await env.resolveCurrentCertificateDecision(approved: false)
                    }
                }
            )
        }
    }

    private var certificateDecisionBinding: Binding<CertificateDecisionRequest?> {
        Binding(
            get: { env.certificateDecisionRequest },
            set: { _ in }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch env.rootState {
        case .loading:
            StartScreen()

        case .setupPin:
            PinCodeScreen(viewModel: PinCodeViewModel(mode: .setup, env: env))

        case .locked:
            PinCodeScreen(viewModel: PinCodeViewModel(mode: .unlock, env: env))

        case .welcome(let availability):
            RouterView { _ in
                WelcomeScreen(availability: availability)
            }

        case .main:
            RouterView { _ in
                MainTabScreen(appEnv: env)
                    .id(env.clientScopeRevision)
            }

        case .failed(let reason):
            VStack(spacing: 16) {
                Text(.globalStartupError)
                    .font(.headline)
                Text(reason)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button(.globalRetry) {
                    Task {
                        await env.retryBootstrap()
                    }
                }
            }
            .padding()
        }
    }
}

private struct CallOverlay: View {
    @ObservedObject var calls: CallsModel

    var body: some View {
        if let call = calls.activeCall, call.direction == .outgoing || !call.isIncomingRinging || call.isKnownToCallKit {
            CallScreen(calls: calls, call: call)
                .id(call.id)
                .onAppear {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                }
                .transition(.opacity)
                .zIndex(1000)
        }
    }
}
