import SwiftfulRouting
import SwiftUI

/// The lists' models, kept here so the layout can change under them (a
/// window made narrow or wide) without a list reloading.
@MainActor
final class MainListModels: ObservableObject {
    let contacts: ContactsListViewModel
    let chats: ChatsListViewModel
    let calls: CallsListViewModel

    init(appEnv: AppEnvironment) {
        contacts = ContactsListViewModel(appEnv: appEnv)
        chats = ChatsListViewModel(appEnv: appEnv)
        calls = CallsListViewModel(appEnv: appEnv)
    }
}

/// The signed-in app in the layout AppLayout picks: the phone's tabs
/// (MobileTabsScreen), or on a desk -- the Mac, an iPad held sideways --
/// the list and the open chat side by side (DesktopScreen), as
/// anotherim-js switches its app shell at 720px (the user, 2026-10-10:
/// "anotherim-js works on both desktop and Android. Same should be for
/// Swift version").
struct MainScreen: View {
    @ObservedObject private var appEnv: AppEnvironment
    @StateObject private var lists: MainListModels

    init(appEnv: AppEnvironment) {
        _appEnv = ObservedObject(wrappedValue: appEnv)
        _lists = StateObject(wrappedValue: MainListModels(appEnv: appEnv))
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = AppLayout.resolve(device: .current, size: proxy.size)
            Group {
                switch layout {
                case .desktop:
                    DesktopScreen(appEnv: appEnv, lists: lists)

                case .mobile:
                    RouterView { router in
                        MobileTabsScreen(appEnv: appEnv, lists: lists)
                            .openingNotifiedChats(appEnv, router: router)
                    }
                }
            }
            .environment(\.appLayout, layout)
        }
        .task {
            await lists.calls.activate()
        }
        .onChange(of: appEnv.accountsRevision) { _, _ in
            Task {
                await lists.chats.accountsDidChange()
            }
            Task {
                await lists.contacts.accountsDidChange()
            }
            Task {
                await lists.calls.accountsDidChange()
            }
        }
    }
}
