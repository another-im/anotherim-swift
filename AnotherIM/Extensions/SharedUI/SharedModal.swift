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
/// `sharedPageBar(...)`: Back where it was pushed, the cross at the root
/// of a modal (or of the wide window's info panel), and a find field under
/// the title when it has one. A page that leaves for the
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

extension View {
    /// A sheet of the modal's own size on an iPad or a Mac, where the system's is too low for a page; the
    /// system's share sheet and a sheet with a size of its own keep `sheet`.
    func sharedSheet<Content: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().presentationSizing(SharedModalSize.page)
        }
    }

    func sharedSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { item in
            content(item).presentationSizing(SharedModalSize.page)
        }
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

// MARK: - The page's bar
/// A find field under a page's title.
struct SharedPageSearch {
    let text: Binding<String>
    let prompt: String
    /// "2 of 14" at the field's end while it filters.
    var count: String?
    /// Takes the keys as the page comes, in the wide window (on a phone the
    /// keyboard would pop before anything was asked for).
    var focusesOnAppear = false
}

/// The one peer a page is about (a contact's page, a group's): once the
/// page's big picture and name have scrolled away, the bar wears them as
/// the chat header does (`ChatHeaderIdentityLabel`), in place of the title.
struct SharedPagePeer {
    let name: String
    let line: ChatHeaderLine
    let avatar: AnyView

    /// How far the page scrolls before the bar takes the peer: the big
    /// picture and the name under it gone under the bar.
    static let revealOffset: CGFloat = SharedListRowIconSize.large.size + 40
}

extension View {
    /// A page's bar, wherever the page is: pushed, Back at its leading
    /// edge; at the root of a modal, the cross that closes it in Back's
    /// place (Esc on a keyboard: back a page, then closed); at the root of
    /// the wide window's info panel, the cross that shuts the panel, at
    /// the trailing edge. `search` puts a find field under the title;
    /// `peer` is who the page is about, for the bar once the page has
    /// scrolled.
    ///
    /// In a modal the title is centred, in the wide window too, and on a
    /// phone's sheet, which has no status bar over it, there is room for
    /// the grabber over the row. A page pushed among the settings keeps
    /// its centred title, as the pages beside it have.
    func sharedPageBar<Trailing: View>(
        title: String,
        subtitle: String? = nil,
        search: SharedPageSearch? = nil,
        peer: SharedPagePeer? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) -> some View {
        modifier(SharedPageBar(
            title: title,
            subtitle: subtitle,
            search: search,
            peer: peer,
            trailing: trailing
        ))
    }
}

private struct SharedPageBar<Trailing: View>: ViewModifier {
    @Environment(\.sharedModal) private var modal
    @Environment(\.isWideWindow) private var isWideWindow
    let title: String
    let subtitle: String?
    let search: SharedPageSearch?
    let peer: SharedPagePeer?
    let trailing: () -> Trailing
    @State private var showsPeer = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > SharedPagePeer.revealOffset
            } action: { _, scrolledPast in
                guard peer != nil, scrolledPast != showsPeer else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    showsPeer = scrolledPast
                }
            }
            .sharedTopBar(
                leads: false,
                centred: modal != nil,
                onSheet: modal != nil && !isWideWindow,
                leading: {
                    PageBackButton()
                    if modal != nil {
                        PageCloseButton()
                    }
                },
                identity: {
                    // One view for the bar's row, the two crossing in it.
                    ZStack(alignment: modal != nil ? .center : .leading) {
                        if showsPeer, let peer {
                            ChatHeaderIdentityLabel(name: peer.name, line: peer.line, centred: modal != nil) {
                                peer.avatar
                            }
                            .transition(.opacity)
                        } else {
                            SharedTopBarTitle(title: title, subtitle: subtitle, centred: modal != nil)
                                .transition(.opacity)
                        }
                    }
                },
                trailing: {
                    trailing()
                    if modal == nil {
                        PageCloseButton()
                    }
                },
                expandable: { _ in
                    if let search {
                        SharedPageSearchField(search: search)
                    }
                }
            )
    }
}

/// Back, on a pushed page; none at the root of a modal, of the info panel
/// or of the settings pane.
struct PageBackButton: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.isSettingsPaneRoot) private var isSettingsPaneRoot

    var body: some View {
        if !isInfoPanelRoot, !isModalRoot, !isSettingsPaneRoot {
            SharedTopBarButton(image: Image(systemName: "chevron.left")) {
                router.dismissScreen()
            }
            .keyboardShortcut(modal != nil ? .cancelAction : nil)
        }
    }
}

/// The cross: the modal's and the info panel's, at their roots.
private struct PageCloseButton: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.chatPane) private var chatPane

    var body: some View {
        if let modal {
            if isModalRoot {
                button { modal.close(from: router) }
                    .keyboardShortcut(.cancelAction)
            }
        } else if isInfoPanelRoot {
            button { chatPane?.closeInfo() }
        }
    }

    private func button(_ action: @escaping () -> Void) -> some View {
        SharedTopBarButton(image: Image(systemName: "xmark"), action: action)
            .accessibilityLabel(String(localized: "Main.info.close", defaultValue: "Close"))
    }
}

/// The find field: slim, under the title, the glass inside it and the
/// count at its end while it filters (muc-details.ts `.filter`, the chat
/// picker's `.picker-search`).
struct SharedPageSearchField: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let search: SharedPageSearch
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .accessibilityHidden(true)
            TextField(search.prompt, text: search.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
            if let count = search.count {
                Text(count)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !search.text.wrappedValue.isEmpty {
                Button {
                    search.text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: .globalCancel))
            }
        }
        .font(SharedStyle.Fonts.subheadline)
        .padding(.horizontal, SharedStyle.Space.x12)
        .frame(minHeight: 36)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous))
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.bottom, SharedStyle.Space.x8)
        .onAppear {
            if search.focusesOnAppear, isWideWindow { isFocused = true }
        }
    }
}
