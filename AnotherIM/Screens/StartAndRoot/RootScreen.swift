import SwiftfulRouting
import SwiftUI
import UIKit

/// The root switch over `AppEnvironment.rootState`: the storage gate (PIN
/// setup or unlock), the welcome card, the tabs. The certificate-approval
/// sheet of the FFI app went with it (TACKY-MIGRATION.md §5, D3) and came
/// back as the backend's: a certificate its TLS refused arrives as `account
/// CertificateUntrusted` and is asked about here (CertificatePromptSheet,
/// Features/Certificates), the user's answer stored by the backend.
struct RootScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    /// The UI redesign: the new screens take over the gate and the main
    /// screen as they come; phase 6 drops the switch.
    private let newUI = UserDefaults.standard.bool(forKey: "NewUI")

    var body: some View {
        ZStack {
            content
            // The new UI's shell shows its own call screen; over its lock screen this one still does.
            if let calls = env.calls, !newUI || env.rootState != .main {
                CallOverlay(calls: calls)
            }
        }
        // The new UI asks its own way (LiveRoot, the shell).
        .sheet(item: Binding(
            get: { newUI ? nil : env.pendingCertificate },
            set: { if $0 == nil { env.dismissPendingCertificate() } }
        )) { certificate in
            CertificatePromptSheet(certificate: certificate)
                .environmentObject(env)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch env.rootState {
        case .loading:
            StartScreen()

        case _ where newUI:
            LiveRoot(env: env)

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
