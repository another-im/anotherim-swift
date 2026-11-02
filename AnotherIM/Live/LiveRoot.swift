import AnotherComponents
import AnotherModels
import AnotherModelsFixtures
import LockCore
import LockUI
import OnboardingUI
import SecurityUI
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
            // A sign-up's certificate is asked about here; the shell asks its own.
            WelcomeView(client: .live(env))
                .certificatePrompt(.live(env))

        case .main:
            LiveShell(env: env)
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
        return ShellClients(
            settings: .live(env), accounts: .live(env), onboarding: .live(env), chatList: chatList,
            conversation: conversation, compose: .live(env), details: .live(env, conversation: conversation, chatList: chatList),
            media: .live(env, context: conversations, conversation: conversation), security: .live(env), calls: calls, callVideo: CallVideo.liveView(env),
            avatars: .live(env), call: calls.start
        )
    }

    /// Every client on fixtures (`-ShellFixtures YES`); `-CallScreen audio|video|incoming|ended|group` starts with a call,
    /// `-ShellCertificate YES` with a certificate to ask about.
    @MainActor
    static func fixture() -> ShellClients {
        let calls = CallsClient.fixture(Fixtures.callsState(UserDefaults.standard.string(forKey: "CallScreen")))
        return ShellClients(
            settings: .fixture(), accounts: .fixture(), onboarding: .fixture(), chatList: .fixture(),
            conversation: .fixture(), compose: .fixture(), details: .fixture(), media: .fixture(),
            security: .fixture(question: UserDefaults.standard.bool(forKey: "ShellCertificate") ? Fixtures.certificateQuestion : nil), calls: calls,
            callVideo: { source in
                AnyView(LinearGradient(colors: source == .remote ? [.teal, .indigo] : [.orange, .pink], startPoint: .top, endPoint: .bottom))
            },
            avatars: .none, call: calls.start
        )
    }
}
