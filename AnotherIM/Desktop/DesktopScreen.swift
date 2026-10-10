import SwiftfulRouting
import SwiftUI

/// The desktop layout, anotherim-js's app shell on a desk: the chat list in
/// a column on the left, its header ours (DesktopListHeaderMe) with the
/// account menu holding what the phone's tabs held, and the open chat filling the
/// rest. Each side has a navigation stack of its own: the list's for the
/// contacts, the calls and the settings, the chat's for what is opened from
/// it. On the Mac the window buttons float over the list's header
/// (MacWindowChrome, SharedTopBar).
struct DesktopScreen: View {
    @ObservedObject private var appEnv: AppEnvironment
    @ObservedObject private var chrome = MacWindowChrome.shared
    private let lists: MainListModels
    @StateObject private var pane = ChatPaneModel()
    /// Our accounts with their connection and nick, for the list's header.
    @StateObject private var accounts: SettingsViewModel
    /// The list's width as kept (DesktopListWidth), and while a drag lasts.
    @State private var keptListWidth = DesktopListWidth.remembered()
    @State private var draggedListWidth: CGFloat?

    init(appEnv: AppEnvironment, lists: MainListModels) {
        _appEnv = ObservedObject(wrappedValue: appEnv)
        self.lists = lists
        _accounts = StateObject(wrappedValue: SettingsViewModel(appEnv: appEnv))
    }

    var body: some View {
        // The window's width, for the list's half of it, is what the reader
        // is offered, never what the panes inside it take: no width is
        // measured off the panes and fed back to them (the hangs of
        // 2026-10-10); only the divider's drag changes the list.
        GeometryReader { proxy in
            panes(window: proxy.size.width.rounded())
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .environment(\.chatPane, pane)
        .environment(\.openChatKey, pane.chat?.key)
        // A tapped notice opens its chat here, in this layout's own pane.
        .openingNotifiedChats(appEnv, router: nil) { [pane] in pane }
        .task {
            await lists.chats.activate()
        }
        .task(id: appEnv.accountsRevision) {
            await accounts.activate()
        }
    }

    private func panes(window: CGFloat) -> some View {
        let listWidth = listWidth(window: window)
        return HStack(spacing: 0) {
            RouterView { router in
                ChatsListScreen(
                    viewModel: lists.chats,
                    desktop: actions(router),
                    onNewChat: { showContacts(router) }
                )
            }
            .frame(width: listWidth)

            DesktopPaneDivider(
                width: listWidth,
                window: window,
                minimum: listMinimum,
                onDrag: { draggedListWidth = $0 },
                onCommit: { width in
                    draggedListWidth = nil
                    keptListWidth = width
                    DesktopListWidth.remember(width)
                }
            )

            chatPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The list's least: wider when the window buttons take more room.
    private var listMinimum: CGFloat {
        DesktopListWidth.minimum(windowButtons: chrome.leadingInset)
    }

    private func listWidth(window: CGFloat) -> CGFloat {
        DesktopListWidth.clamp(draggedListWidth ?? keptListWidth, window: window, minimum: listMinimum)
    }

    @ViewBuilder
    private var chatPane: some View {
        if let chat = pane.chat {
            RouterView { _ in
                chat.make()
            }
            .id(chat.id)
        } else {
            Text(String(localized: "Desktop.noChat", defaultValue: "Choose a chat to start messaging"))
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .padding(.horizontal, SharedStyle.Padding.medium)
                .padding(.vertical, SharedStyle.Spacing.medium)
                .background(.ultraThinMaterial, in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gradientBackground()
        }
    }

    /// The account the header shows: the first one switched on, as the
    /// list's own order has them, else the first.
    private var headerAccount: SettingsAccountState? {
        accounts.accounts.first { $0.record.enabled } ?? accounts.accounts.first
    }

    private func actions(_ router: AnyRouter) -> DesktopListActions {
        DesktopListActions(
            account: { headerAccount },
            openAccount: { account in
                router.showScreen(.push) { _ in
                    AccountSettingsScreen(viewModel: AccountSettingsViewModel(appEnv: appEnv, account: account.record))
                }
            },
            openNotifications: {
                // The app's own page in the system's notification settings.
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            },
            openSettings: {
                router.showScreen(.push) { _ in
                    SettingsScreen(viewModel: SettingsViewModel(appEnv: appEnv), presentation: .pane)
                }
            },
            openContacts: { showContacts(router) },
            openCalls: {
                router.showScreen(.push) { inner in
                    CallsListScreen(viewModel: lists.calls, isActive: true, onBack: { inner.dismissScreen() })
                }
            },
            openSavedMessages: { owner in
                pane.open(ChatPaneModel.ChatKey(owner: owner, peer: owner)) {
                    ChatScreen(viewModel: ChatViewModel(appEnv: appEnv, owner: owner, peer: owner))
                }
            }
        )
    }

    private func showContacts(_ router: AnyRouter) {
        router.showScreen(.push) { inner in
            ContactsListScreen(viewModel: lists.contacts, onBack: { inner.dismissScreen() })
                .task {
                    await lists.contacts.activate()
                }
        }
    }
}
