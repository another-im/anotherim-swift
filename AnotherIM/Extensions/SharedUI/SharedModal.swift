import SwiftfulRouting
import SwiftUI

/// The app's one modal: what opens over the window rather than beside or
/// in place of the chat -- a contact's page from the lists, the chat's info
/// and a room's members where the window is not wide (the wide one opens
/// them in its info panel, at its right, as Telegram for macOS does: they
/// are about the chat open beside it), the forward picker, and whatever
/// comes later (service discovery and the like). anotherim-js draws every such dialog in one frame (views/sheet.ts
/// `<aim-sheet>`): a card over a scrim on a desktop, the whole window at
/// phone width. Here the frame is the system's own: a sheet on the iPhone,
/// a centred window of `SharedModalSize` over the dimmed window on an iPad
/// or a Mac, where Esc closes it.
///
/// Opened with `AnyRouter.showModal(in:size:_:)`; a page already in a modal
/// opens the next one in it, pushed. Each page draws its bar with
/// `kitPageChrome(...)`: Back where it was pushed, the cross at the root
/// of a modal (or of the wide window's info panel), and with
/// `kitPageChromeStrip(...)` a find field under the title. A page that leaves for the
/// window -- a chat opened, a nick mentioned in the composer -- closes the
/// modal first (`AnyRouter.leaveModal`), and what it asked for is done on
/// the opener's router once the modal is down: done while it was going,
/// the push was lost or landed under it.
@MainActor
final class SharedModal {
    /// The router of the page that opened the modal.
    let opener: AnyRouter
    /// the chat it was opened over, if any
    let chat: ChatViewModel?
    private var afterClose: ((AnyRouter) -> Void)?

    init(opener: AnyRouter, chat: ChatViewModel? = nil) {
        self.opener = opener
        self.chat = chat
    }

    /// Down from any of its pages (`router` is the page's), then `next` on
    /// the opener's router.
    func close(from router: AnyRouter, then next: ((AnyRouter) -> Void)? = nil) {
        afterClose = next
        router.dismissEnvironment()
    }

    fileprivate func didClose() {
        let next = afterClose
        afterClose = nil
        next?(opener)
    }
}

/// The modal's size on an iPad or a Mac: anotherim-js's card, a fixed width
/// and a list's height, never past the window. The iPhone's sheet has the
/// screen's.
struct SharedModalSize: PresentationSizing {
    let width: CGFloat
    let height: CGFloat

    /// A list to pick from or read through (chat-picker.ts's 560).
    static let list = SharedModalSize(width: 560, height: 680)
    /// A page of facts and actions (sheet.ts's 480).
    static let page = SharedModalSize(width: 480, height: 680)

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: width, height: height)
    }
}

extension EnvironmentValues {
    /// The modal the page is in; nil outside one.
    @Entry var sharedModal: SharedModal?
    /// Set on the page at the root of a modal: it has no way back.
    @Entry var isModalRoot = false
}

extension AnyRouter {
    /// `content` in the modal: a new one over the window, or, from a page
    /// already in one (`modal`), its next page.
    @MainActor
    func showModal<Content: View>(
        in modal: SharedModal? = nil,
        size: SharedModalSize = .page,
        chat: ChatViewModel? = nil,
        @ViewBuilder _ content: @escaping () -> Content
    ) {
        if let modal {
            showScreen(.push) { _ in
                content()
                    .environment(\.sharedModal, modal)
            }
            return
        }
        let modal = SharedModal(opener: self, chat: chat)
        showScreen(.sheet, onDismiss: {
            MainActor.assumeIsolated { modal.didClose() }
        }, destination: { _ in
            content()
                .environment(\.sharedModal, modal)
                .environment(\.isModalRoot, true)
                .presentationSizing(size)
        })
    }

    /// The next page of the modal the page is in (`modal`), or of the stack
    /// it is in outside one. A plain push from a modal's page would leave
    /// the next page without `sharedModal`, its bar taken for a pane's.
    @MainActor
    func showPage<Content: View>(in modal: SharedModal?, @ViewBuilder _ content: @escaping () -> Content) {
        if let modal {
            showModal(in: modal, content)
        } else {
            showScreen(.push) { _ in content() }
        }
    }

    /// Something a page does on the window (`next`, given the router to do
    /// it on): from a modal, once the modal is down, on its opener's
    /// router; elsewhere at once, on this one.
    @MainActor
    func leaveModal(_ modal: SharedModal?, then next: @escaping (AnyRouter) -> Void) {
        if let modal {
            modal.close(from: self, then: next)
        } else {
            next(self)
        }
    }
}
