import SwiftfulRouting
import SwiftUI

/// The chat a tapped notice asks to open (its thread, `<account>|<chat>`),
/// kept until the main screen takes it: a tap that launches the app comes
/// before any screen is up, and one behind the PIN waits for the unlock.
@MainActor
final class AppNotificationRoute: ObservableObject {
    @Published private(set) var pending: ChatPaneModel.ChatKey?

    func request(account: BareJID, chat: BareJID) {
        pending = ChatPaneModel.ChatKey(owner: account, peer: chat)
    }

    /// The request, once; nil when there is none.
    func take() -> ChatPaneModel.ChatKey? {
        defer { pending = nil }
        return pending
    }
}

/// Opens the chat a tapped notice names: in the desktop layout's chat pane,
/// or pushed onto the phone layout's stack (`AnyRouter.showChat`).
struct NotificationChatOpener: ViewModifier {
    let appEnv: AppEnvironment
    let router: AnyRouter?
    let pane: () -> ChatPaneModel?
    @ObservedObject var route: AppNotificationRoute

    func body(content: Content) -> some View {
        content
            .onAppear(perform: open)
            .onChange(of: route.pending) { _, _ in open() }
    }

    private func open() {
        guard route.pending != nil else { return }
        let pane = pane()
        guard pane != nil || router != nil, let key = route.take() else { return }
        let make: @MainActor () -> ChatScreen = { [appEnv] in
            ChatScreen(viewModel: .init(appEnv: appEnv, owner: key.owner, peer: key.peer, displayName: key.peer.rawValue))
        }
        if let pane {
            pane.open(key, make: make)
        } else {
            router?.showChat(in: nil, owner: key.owner, peer: key.peer, make)
        }
    }
}

extension View {
    /// Open the chats tapped notices name, from this screen on.
    func openingNotifiedChats(_ appEnv: AppEnvironment, router: AnyRouter?, pane: @escaping () -> ChatPaneModel? = { nil }) -> some View {
        modifier(NotificationChatOpener(appEnv: appEnv, router: router, pane: pane, route: appEnv.notificationRoute))
    }
}
