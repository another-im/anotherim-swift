import SwiftfulRouting
import SwiftUI

/// The chat beside the list in the desktop layout (DesktopScreen), as
/// anotherim-js's app shell has the list and the open chat side by side on
/// a desk: opening a chat from anywhere puts it here, in place of the one
/// that was open, with a navigation stack of its own for what is pushed from
/// it (the contact's details, a room's members).
@MainActor
final class ChatPaneModel: ObservableObject {
    struct Chat: Identifiable {
        let id = UUID()
        let key: ChatKey
        let make: @MainActor () -> ChatScreen
    }

    /// Which conversation: the account it is in and the peer or room.
    struct ChatKey: Hashable {
        let owner: BareJID
        let peer: BareJID
    }

    @Published private(set) var chat: Chat?

    /// The same conversation again keeps the one on screen (its scroll, a draft being typed).
    func open(_ key: ChatKey, make: @escaping @MainActor () -> ChatScreen) {
        guard chat?.key != key else { return }
        chat = Chat(key: key, make: make)
    }

    func close() {
        chat = nil
    }
}

private struct ChatPaneKey: EnvironmentKey {
    static let defaultValue: ChatPaneModel? = nil
}

private struct IsChatPaneRootKey: EnvironmentKey {
    static let defaultValue = false
}

private struct OpenChatKeyKey: EnvironmentKey {
    static let defaultValue: ChatPaneModel.ChatKey? = nil
}

extension EnvironmentValues {
    /// The desktop layout's chat pane; nil in the phone layout, where a chat is pushed.
    var chatPane: ChatPaneModel? {
        get { self[ChatPaneKey.self] }
        set { self[ChatPaneKey.self] = newValue }
    }

    /// The conversation open in the desktop chat pane, which its list row shows.
    var openChatKey: ChatPaneModel.ChatKey? {
        get { self[OpenChatKeyKey.self] }
        set { self[OpenChatKeyKey.self] = newValue }
    }

    /// Whether this is the chat at the root of the desktop chat pane, which has nothing to go back to.
    var isChatPaneRoot: Bool {
        get { self[IsChatPaneRootKey.self] }
        set { self[IsChatPaneRootKey.self] = newValue }
    }
}

extension AnyRouter {
    /// A conversation opened: in the desktop chat pane when there is one,
    /// pushed onto this router's stack otherwise (the phone layout).
    @MainActor
    func showChat(
        in pane: ChatPaneModel?,
        owner: BareJID,
        peer: BareJID,
        _ make: @escaping @MainActor () -> ChatScreen
    ) {
        if let pane {
            pane.open(ChatPaneModel.ChatKey(owner: owner, peer: peer), make: make)
        } else {
            showScreen(.push) { _ in
                make()
            }
        }
    }
}
