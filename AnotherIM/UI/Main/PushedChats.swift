import SwiftfulRouting
import SwiftUI

/// the chats pushed on a phone, at most two, so back always ends at the list soon: one opened from another lies over
/// it, one opened from there takes its place, and the one below opened again is gone back to
@MainActor
enum PushedChats {
    @MainActor @Observable
    final class Page {
        fileprivate(set) var chat: ChatViewModel
        @ObservationIgnored fileprivate var leave: () -> Void = {}
        @ObservationIgnored fileprivate weak var mark: UIView?

        fileprivate init(_ chat: ChatViewModel) {
            self.chat = chat
        }

        /// asked of the stack itself: a page may outlive it (the account switched off, the screens locked away)
        fileprivate var isOnStack: Bool {
            var responder: UIResponder? = mark
            while let next = responder, !(next is UIViewController) { responder = next.next }
            return (responder as? UIViewController)?.navigationController?.viewIfLoaded?.window != nil
        }
    }

    private struct Held {
        weak var page: Page?
    }

    private static var held: [Held] = []

    /// from the bottom up
    static var pages: [Page] {
        held.compactMap(\.page).filter { $0.isOnStack }
    }

    /// `replacing`: a chat opened from the page of the one on top takes its place
    static func show(_ chat: ChatViewModel, replacing: Bool, on router: AnyRouter) {
        let pages = pages
        guard let top = pages.last else { return push(chat, on: router) }
        if top.chat.isSameChat(as: chat) {
            top.chat = chat
        } else if let below = pages.dropLast().last, below.chat.isSameChat(as: chat) {
            // the one below keeps its place, unless the new one came with something to do
            if chat.landingTimestamp != 0 || chat.pendingForward != nil || !chat.draftText.isEmpty { below.chat = chat }
            top.leave()
        } else if replacing || pages.count > 1 {
            top.chat = chat
        } else {
            push(chat, on: router)
        }
    }

    private static func push(_ chat: ChatViewModel, on router: AnyRouter) {
        let page = Page(chat)
        held = pages.map(Held.init) + [Held(page: page)]
        router.showScreen(.push, onDismiss: { [weak page] in
            MainActor.assumeIsolated { held.removeAll { $0.page == nil || $0.page === page } }
        }, destination: { router in
            PushedChat(page: page, leave: router.dismissScreen)
        })
    }
}

private struct PushedChat: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    let page: PushedChats.Page
    let leave: () -> Void

    var body: some View {
        ChatScreen(viewModel: page.chat)
            .id(ObjectIdentifier(page.chat))
            .environment(\.replaceChat) { page.chat = $0 }
            .onAppear { page.leave = leave }
            .background { StackMark(page: page) }
            .onChange(of: env.accountsRevision) {
                if !ChatPane.isOpenable(page.chat, among: env.accounts) { router.dismissScreenStack() }
            }
    }
}

private struct StackMark: UIViewRepresentable {
    let page: PushedChats.Page

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        page.mark = view
        return view
    }

    func updateUIView(_: UIView, context _: Context) {}
}
