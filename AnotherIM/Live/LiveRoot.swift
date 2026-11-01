import LockCore
import LockUI
import OnboardingUI
import SwiftUI

/// The new UI over the app's environment: the storage gate, the welcome,
/// then the shell, as `AppEnvironment.rootState` says. The Mac's window,
/// and the iPhone's under `-NewUI`.
struct LiveRoot: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        switch env.rootState {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .setupPin:
            LockScreen(model: LockModel(mode: .setUp, client: .live(env)))

        case .locked:
            LockScreen(model: LockModel(mode: .unlock, client: .live(env)))

        case .welcome:
            WelcomeView(client: .live(env))

        case .main:
            AppShell(settings: .live(env), accounts: .live(env), onboarding: .live(env), chatList: .live(env))
                .id(env.clientScopeRevision)

        case .failed(let reason):
            ContentUnavailableView {
                Label("The app could not start", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: reason)
            } actions: {
                Button("Try Again") { Task { await env.retryBootstrap() } }
            }
        }
    }
}
