import AnotherDesign
import AnotherModels
import CallsCore
import CallsUI
import LockCore
import LockUI
import OnboardingUI
import SecurityUI
import SwiftUI

/// The UI over the app's environment: the storage gate, the welcome, then
/// the shell, as `AppEnvironment.rootState` says, in the appearance the
/// settings chose and the app's accent.
struct LiveRoot: View {
    @ObservedObject var env: AppEnvironment
    @AppStorage(Appearance.key) private var appearance: Appearance = .system
    /// Read so a new accent redraws the app (`Color.accent` reads it).
    @AppStorage(AccentChoice.storageKey) private var accent = AccentChoice.indigo

    var body: some View {
        Group {
            if env.rootState == .main {
                LiveShell(env: env)
                    .id(env.clientScopeRevision)
            } else {
                gate.modifier(GateCall(env: env))
            }
        }
        .tint(accent.color)
        #if os(iOS)
        .toggleStyle(.systemSwitch)
        #endif
        .preferredColorScheme(appearance.colorScheme)
    }

    @ViewBuilder private var gate: some View {
        switch env.rootState {
        case .loading, .main:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .setUp:
            LockScreen(model: LockModel(mode: .setUp, client: .live(env)))

        case .locked:
            LockScreen(model: LockModel(mode: .unlock, client: .live(env)))

        case .welcome:
            // A sign-up's certificate is asked about here; the shell asks its own.
            WelcomeView(client: .live(env))
                .certificatePrompt(.live(env))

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

/// A call before the shell: CallKit answers on a locked phone, and the call
/// runs while the store waits for the PIN.
private struct GateCall: ViewModifier {
    let env: AppEnvironment
    @State private var model: CallModel

    init(env: AppEnvironment) {
        self.env = env
        _model = State(initialValue: CallModel(client: .live(env)))
    }

    func body(content: Content) -> some View {
        content.callScreen(model, video: CallVideo.liveView(env), groupTitle: \.jid)
    }
}

/// The shell over clients made once per client scope: a client keeps what
/// it learnt (the conversations' rows and files, which the media viewer
/// reads), and a new one each time the root redraws knew nothing.
private struct LiveShell: View {
    @State private var clients: ShellClients

    init(env: AppEnvironment) {
        _clients = State(initialValue: .live(env))
    }

    var body: some View {
        AppShell(clients: clients)
    }
}

extension ShellClients {
    /// The backend's clients; calls go to the calls model.
    @MainActor
    static func live(_ env: AppEnvironment) -> ShellClients {
        let conversations = LiveConversations(env)
        let conversation = ConversationClient.live(env, context: conversations)
        let chatList = ChatListClient.live(env)
        let calls = CallsClient.live(env)
        let compose = ComposeClient.live(env)
        let details = ChatDetailsClient.live(env, conversation: conversation, chatList: chatList)
        return ShellClients(
            settings: .live(env), accounts: .live(env), onboarding: .live(env), chatList: chatList,
            conversation: conversation, compose: compose, details: details,
            media: .live(env, context: conversations, conversation: conversation), security: .live(env), lock: .newPin(env), calls: calls, callVideo: CallVideo.liveView(env),
            contacts: .live(env, compose: compose, details: details), avatars: .live(env), call: calls.start
        )
    }
}

extension Appearance {
    /// Where the settings keep it.
    static let key = "AppAppearance"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
