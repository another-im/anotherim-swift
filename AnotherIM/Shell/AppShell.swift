import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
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
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            if width == .compact {
                PhoneTabs()
            } else {
                Columns(section: nil)
            }
            #else
            Columns(section: nil)
            #endif
        }
        .tint(.accent)
    }
}

#if os(iOS)
private struct PhoneTabs: View {
    var body: some View {
        TabView {
            Tab("Chats", systemImage: "message") { Columns(section: .chats) }
            Tab("Calls", systemImage: "phone") { Columns(section: .calls) }
            Tab("Settings", systemImage: "gear") { SettingsPlaceholder() }
        }
        .modifier(MinimizeTabBarOnScroll())
    }
}
#endif

/// The list beside the chat (collapsing to one stack on a phone by itself),
/// the chat's info in an inspector. `section` nil: the list switches itself.
private struct Columns: View {
    let section: ShellSection?
    @State private var picked: ShellSection = .chats
    // -ShellChat <jid> and -ShellInfo YES open a chat and its info at launch,
    // for screenshots where nothing taps (the Mac).
    @State private var selection = UserDefaults.standard.string(forKey: "ShellChat").map { ChatID(account: Fixtures.account, jid: $0) }
    @State private var showsInfo = UserDefaults.standard.bool(forKey: "ShellInfo")
    @State private var showsSettings = false

    private var shown: ShellSection { section ?? picked }

    var body: some View {
        NavigationSplitView {
            list
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
                .safeAreaInset(edge: .bottom) {
                    if section == nil {
                        Picker("Section", selection: $picked) {
                            Label("Chats", systemImage: "message").tag(ShellSection.chats)
                            Label("Calls", systemImage: "phone").tag(ShellSection.calls)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(Space.medium)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                    }
                }
                .toolbar {
                    if section == nil {
                        ToolbarItem {
                            #if os(macOS)
                            SettingsLink { Label("Settings", systemImage: "gear") }
                            #else
                            Button("Settings", systemImage: "gear") { showsSettings = true }
                            #endif
                        }
                    }
                }
                .sheet(isPresented: $showsSettings) { SettingsPlaceholder() }
        } detail: {
            if shown == .chats, let chat = selection.flatMap({ id in Fixtures.chats.first { $0.id == id } }) {
                ChatPlaceholder(chat: chat, showsInfo: $showsInfo)
            } else {
                ContentUnavailableView(shown == .chats ? "No chat selected" : "No call selected", systemImage: shown == .chats ? "bubble.left.and.bubble.right" : "phone")
            }
        }
    }

    @ViewBuilder private var list: some View {
        switch shown {
        case .chats:
            // ponytail: a stand-in list until FeatureChatList, only to drive the shell.
            List(Fixtures.chats, selection: $selection) { chat in
                PeerRow(
                    Text(verbatim: chat.title),
                    subtitle: chat.last.map { Text(verbatim: $0.text) },
                    avatar: Avatar(name: chat.title, jid: chat.id.jid, shape: chat.isRoom ? .room : .person, presence: chat.presence)
                )
                .tag(chat.id)
            }
            .navigationTitle("Chats")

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

/// Stands in for FeatureSettings: a tab on iOS, the Settings window on the Mac.
struct SettingsPlaceholder: View {
    var body: some View {
        NavigationStack {
            Form {
                PeerHeader(Text(verbatim: Fixtures.accounts[0].name), subtitle: Text(verbatim: Fixtures.accounts[0].jid), avatar: Avatar(name: "Me", jid: Fixtures.account), size: .large)
                    .listRowBackground(Color.clear)
                Section {
                    NavigationLink { Text(verbatim: "Privacy") } label: { Label("Privacy", systemImage: "hand.raised") }
                    NavigationLink { Text(verbatim: "Appearance") } label: { Label("Appearance", systemImage: "paintbrush") }
                    NavigationLink { Text(verbatim: "Notifications") } label: { Label("Notifications", systemImage: "bell") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
        }
        .tint(.accent)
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
