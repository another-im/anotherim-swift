import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ChatListCore
import ChatListUI
import OnboardingUI
import SettingsCore
import SettingsUI
import SwiftUI

/// What the list column shows: the tabs of a phone, the sidebar's switch elsewhere.
enum ShellSection: Hashable {
    case chats, calls
}

/// The new UI's frame (the UI redesign's decisions). A phone gets the tabs
/// Chats · Calls · Settings. The Mac and a wide iPad get one split view, the
/// list beside the chat, with Chats | Calls switched at the foot of the list
/// and Settings in their own window (Mac) or a sheet (iPad): a TabView
/// sidebar around a split view nests two sidebars, and on the Mac the list
/// column slid under the chat. Feature screens fill it as they come; until
/// then fixtures.
struct AppShell: View {
    let settings: SettingsClient
    let accounts: AccountsClient
    let onboarding: OnboardingClient
    @State private var chats: ChatListModel
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    init(settings: SettingsClient, accounts: AccountsClient, onboarding: OnboardingClient, chatList: ChatListClient) {
        (self.settings, self.accounts, self.onboarding) = (settings, accounts, onboarding)
        _chats = State(initialValue: ChatListModel(client: chatList))
    }

    var body: some View {
        Group {
            #if os(iOS)
            if width == .compact {
                PhoneTabs(settings: settings, accounts: accounts, onboarding: onboarding, chats: chats)
            } else {
                Columns(section: nil, settings: settings, accounts: accounts, onboarding: onboarding, chats: chats)
            }
            #else
            Columns(section: nil, settings: settings, accounts: accounts, onboarding: onboarding, chats: chats)
            #endif
        }
        .tint(.accent)
    }
}

#if os(iOS)
private struct PhoneTabs: View {
    let settings: SettingsClient
    let accounts: AccountsClient
    let onboarding: OnboardingClient
    let chats: ChatListModel
    @State private var addingAccount = false

    var body: some View {
        TabView {
            Tab("Chats", systemImage: "message") { Columns(section: .chats, settings: settings, accounts: accounts, onboarding: onboarding, chats: chats) }
                .badge(chats.totalUnread)
            Tab("Calls", systemImage: "phone") { Columns(section: .calls, settings: settings, accounts: accounts, onboarding: onboarding, chats: chats) }
            Tab("Settings", systemImage: "gear") { SettingsView(settings: settings, accounts: accounts, onAddAccount: { addingAccount = true }) }
        }
        .modifier(MinimizeTabBarOnScroll())
        .sheet(isPresented: $addingAccount) { AddAccountView(client: onboarding) }
    }
}
#endif

/// The list beside the chat (collapsing to one stack on a phone by itself),
/// the chat's info in an inspector. `section` nil: the list switches itself.
private struct Columns: View {
    let section: ShellSection?
    let settings: SettingsClient
    let accounts: AccountsClient
    let onboarding: OnboardingClient
    let chats: ChatListModel
    @State private var picked: ShellSection = .chats
    // -ShellChat <jid> and -ShellInfo YES open a chat and its info at launch,
    // for screenshots where nothing taps (the Mac).
    @State private var selection = UserDefaults.standard.string(forKey: "ShellChat").map { ChatID(account: Fixtures.account, jid: $0) }
    @State private var showsInfo = UserDefaults.standard.bool(forKey: "ShellInfo")
    @State private var showsSettings = false
    @State private var addingAccount = false

    private var shown: ShellSection { section ?? picked }

    var body: some View {
        NavigationSplitView {
            list
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
                #if os(iOS)
                .safeAreaInset(edge: .bottom) {
                    if section == nil {
                        sectionPicker
                            .padding(Space.medium)
                            .frame(maxWidth: .infinity)
                            .background(.bar)
                    }
                }
                #endif
                .toolbar {
                    if section == nil {
                        #if os(macOS)
                        // Chats | Calls in the sidebar's toolbar, not a strip at its foot.
                        ToolbarItem(placement: .navigation) { sectionPicker }
                        ToolbarItem { SettingsLink { Label("Settings", systemImage: "gear") } }
                        #else
                        ToolbarItem { Button("Settings", systemImage: "gear") { showsSettings = true } }
                        #endif
                    }
                }
                .sheet(isPresented: $showsSettings) {
                    SettingsView(settings: settings, accounts: accounts, onAddAccount: { addingAccount = true })
                        .sheet(isPresented: $addingAccount) { AddAccountView(client: onboarding) }
                }
        } detail: {
            if shown == .chats, let chat = selection.flatMap(chats.chat) {
                ChatPlaceholder(chat: chat, showsInfo: $showsInfo)
            } else {
                ContentUnavailableView(shown == .chats ? "No chat selected" : "No call selected", systemImage: shown == .chats ? "bubble.left.and.bubble.right" : "phone")
            }
        }
    }

    private var sectionPicker: some View {
        Picker("Section", selection: $picked) {
            Label("Chats", systemImage: "message").tag(ShellSection.chats)
            Label("Calls", systemImage: "phone").tag(ShellSection.calls)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder private var list: some View {
        switch shown {
        case .chats:
            ChatListView(model: chats, selection: $selection)

        case .calls:
            ContentUnavailableView("Calls", systemImage: "phone", description: Text(verbatim: "FeatureCalls, phase 5"))
                .navigationTitle("Calls")
        }
    }
}

/// Stands in for FeatureConversation: the header, the info button, the inspector.
private struct ChatPlaceholder: View {
    let chat: ChatSummary
    @Binding var showsInfo: Bool

    private var avatar: Avatar {
        Avatar(name: chat.title, jid: chat.id.jid, shape: chat.isRoom ? .room : .person, presence: chat.presence)
    }

    var body: some View {
        ContentUnavailableView(chat.title, systemImage: "text.bubble", description: Text(verbatim: "FeatureConversation, phase 3"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.wallpaperBase.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .principal) {
                    PeerHeader(Text(verbatim: chat.title), subtitle: chat.isRoom ? nil : Text(verbatim: "online"), avatar: avatar, size: .compact)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Info", systemImage: "info.circle") { showsInfo.toggle() }
                }
            }
            // The window's name (Window menu, Mission Control); the header shows it.
            .navigationTitle(chat.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // A chat takes the whole screen on a phone, as in every messenger.
            .toolbar(.hidden, for: .tabBar)
            #else
            .toolbar(removing: .title)
            #endif
            .inspector(isPresented: $showsInfo) {
                ScrollView {
                    PeerHeader(Text(verbatim: chat.title), subtitle: Text(verbatim: chat.id.jid), avatar: avatar, size: .large)
                        .padding(.vertical, Space.large)
                }
                .inspectorColumnWidth(min: 260, ideal: 320)
            }
    }
}

/// The tab bar shrinks while scrolling down, on iOS 26 and later.
private struct MinimizeTabBarOnScroll: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
