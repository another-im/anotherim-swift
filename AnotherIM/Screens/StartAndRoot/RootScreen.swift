import SwiftfulRouting
import SwiftUI
import UIKit

enum RootState: Equatable {
    case loading
    case setupLock
    case locked
    case welcome(AccountsAvailability)
    case main
    case failed(String)
}

/// The root switch over `AppEnvironment.rootState`: the storage gate (PIN
/// setup or unlock), the welcome card, the tabs (and the chat beside them
/// in a wide window, `MainScreen`). The certificate-approval
/// sheet of the FFI app went with it (TACKY-MIGRATION.md §5, D3) and came
/// back as the backend's: a certificate its TLS refused arrives as `account
/// CertificateUntrusted` and is asked about here (CertificatePromptSheet,
/// Features/Certificates), the user's answer stored by the backend.
struct RootScreen: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        ZStack {
            content
                // compact rows by default: the system's 44, not the taller rows ios 26 gives a form
                .environment(\.defaultMinListRowHeight, SharedStyle.Row.minHeight)
                // An OMEMO key question waits for the app to be open and
                // for a certificate question to be answered first. It is
                // closed by its own buttons only (Later among them): a write
                // of nil here also comes as one question gives way to the next.
                .sheet(item: Binding(
                    get: { env.rootState == .main && env.pendingCertificate == nil ? env.pendingOMEMOPrompt : nil },
                    set: { _ in }
                )) { prompt in
                    OMEMOPromptSheet(prompt: prompt)
                        .environmentObject(env)
                }
                .modifier(HistoryAskQuestion(
                    sync: env.historySync,
                    isActive: env.rootState == .main && env.pendingCertificate == nil && env.pendingOMEMOPrompt == nil
                ))
            if let calls = env.calls {
                CallOverlay(calls: calls)
            }
        }
        // Never over the lock screen: a store a background wake opened can
        // connect while the PIN screen is up, and the question (trust, or
        // ignore for a week) is the person's after the PIN. It stays queued.
        .sheet(item: Binding(
            get: { showsCertificatePrompt ? env.pendingCertificate : nil },
            set: { if $0 == nil, showsCertificatePrompt { env.dismissPendingCertificate() } }
        )) { certificate in
            CertificatePromptSheet(certificate: certificate)
                .environmentObject(env)
        }
        .modifier(HistoryAskQuestion(
            sync: env.historySync,
            isActive: env.rootState == .main && env.pendingCertificate == nil && env.pendingOMEMOPrompt == nil
        ))
    }

    /// The welcome card (a sign-in's server) and the tabs ask about a certificate; the PIN screens do not.
    private var showsCertificatePrompt: Bool {
        switch env.rootState {
        case .welcome, .main: true
        default: false
        }
    }

    @ViewBuilder
    private var content: some View {
        switch env.rootState {
        case .loading:
            StartScreen()

        case .setupLock:
            DeviceLockScreen(model: DeviceLockModel(mode: .setup, env: env), notices: env.storageNotices)

        case .locked:
            // The phone's own lock (Face ID, Touch ID, the passcode); the PIN
            // only for a store from before whose device slots cannot open it.
            if env.canUnlockWithDevice {
                DeviceLockScreen(model: DeviceLockModel(mode: .unlock, env: env), notices: env.storageNotices)
            } else {
                PinCodeScreen(viewModel: PinCodeViewModel(mode: .unlock, env: env))
            }

        case .welcome(let availability):
            RouterView { _ in
                WelcomeScreen(availability: availability)
                    .xmppLinks(.welcome)
            }

        case .main:
            MainScreen(appEnv: env)
                .id(env.clientScopeRevision)

        case .failed(let reason):
            VStack(spacing: SharedStyle.Space.x16) {
                Text(.globalStartupError)
                    .font(SharedStyle.Fonts.headline)
                Text(reason)
                    .font(SharedStyle.Fonts.footnote)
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
