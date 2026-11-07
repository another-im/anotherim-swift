import AnotherComponents
import AnotherDesign
import AnotherModels
import CallsCore
import CallsUI
import ChatDetailsCore
import ChatDetailsUI
import ChatListCore
import ChatListUI
import ComposeCore
import ComposeUI
import ContactsCore
import ContactsUI
import ConversationCore
import ConversationUI
import LockCore
import LockUI
import MediaCore
import MediaUI
import OnboardingUI
import SecurityCore
import SecurityUI
import SettingsUI
import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#endif

/// What leaves the features for the backend: their clients, and a call to start.
struct ShellClients {
    var settings: SettingsClient
    var accounts: AccountsClient
    var onboarding: OnboardingClient
    var chatList: ChatListClient
    var conversation: ConversationClient
    var compose: ComposeClient
    var details: ChatDetailsClient
    var media: MediaClient
    var security: SecurityClient
    /// The lock's, for Settings' new PIN.
    var lock: LockClient
    var calls: CallsClient
    /// A call's video, drawn by the app.
    var callVideo: @MainActor (CallVideo) -> AnyView
    var contacts: ContactsClient
    var avatars: AvatarPictures
    var call: @MainActor (ChatID, Bool) -> Void
}

/// What the list column shows: the tabs of a phone, the sidebar's switch elsewhere.
enum ShellSection: Hashable {
    case chats, calls, contacts
}

/// What the Mac's menus ask of the focused window's shell.
struct ShellActions {
    var newChat: () -> Void
    var show: (ShellSection) -> Void
    var find: () -> Void
}

extension FocusedValues {
    @Entry var shellActions: ShellActions?
}

/// The app's frame. A phone gets the tabs
/// Contacts · Calls · Chats · Settings, Chats chosen at launch. The Mac and a wide iPad get one split view, the
/// list beside the chat, with Chats | Calls | Contacts switched in the list's toolbar
/// (Mac) or at its foot (iPad) and Settings in their own window (Mac) or a
/// sheet (iPad): a TabView sidebar around a split view nests two sidebars,
/// and on the Mac the list column slid under the chat. Features never see
/// each other: the shell carries a chat from the list, a search hit or New
/// Chat into the conversation, and a message to forward into the picker.
struct AppShell: View {
    let clients: ShellClients
    @State private var chats: ChatListModel
    @State private var callsLog: CallsLogModel
    @State private var call: CallModel
    @State private var contacts: ContactsModel
    /// What an `xmpp:` link asked for, for the chats' column.
    @State private var request: ShellRequest?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    init(clients: ShellClients) {
        self.clients = clients
        _chats = State(initialValue: ChatListModel(client: clients.chatList))
        _callsLog = State(initialValue: CallsLogModel(client: clients.calls))
        _call = State(initialValue: CallModel(client: clients.calls))
        _contacts = State(initialValue: ContactsModel(client: clients.contacts))
    }

    var body: some View {
        Group {
            #if os(iOS)
            if width == .compact {
                PhoneTabs(clients: clients, chats: chats, callsLog: callsLog, call: call, contacts: contacts, request: $request)
            } else {
                Columns(section: nil, clients: clients, chats: chats, callsLog: callsLog, call: call, contacts: contacts, request: $request)
            }
            #else
            Columns(section: nil, clients: clients, chats: chats, callsLog: callsLog, call: call, contacts: contacts, request: $request)
            #endif
        }
        .onOpenURL { url in Task { await open(url) } }
        .callScreen(call, video: clients.callVideo, groupTitle: { chats.title(of: $0) })
        .environment(\.avatarPictures, clients.avatars)
        .certificatePrompt(clients.security)
        .captchaPrompt(clients.security)
        .onChange(of: chats.unreadByChat, initial: true) { _, unread in Self.badge(unread) }
    }

    /// An `xmpp:` link from outside: the chat it names opens, a contact to
    /// add, an invitation to accept or a room to join is asked about, with
    /// the first account.
    /// ponytail: always the first account; a link naming the account (xmpp://acc/…) or a picker if several sign in.
    private func open(_ url: URL) async {
        guard let link = XMPPLink(url.absoluteString), let account = try? await clients.compose.accounts().first?.jid else { return }
        switch link.action {
        case .chat: request = .open(ChatID(account: account, jid: link.jid))
        case .join(let password): request = .join(ChatID(account: account, jid: link.jid), password: password)
        case .addContact(let name): request = .addContact(account: account, address: link.jid, name: name ?? "")
        // Accepted, it makes us mutual contacts at once (#18): asked first.
        case .invitation: request = .invitation(Invitation(account: account, inviter: link.jid, uri: url.absoluteString))
        case .other: break
        }
    }

    /// The icon's count, and the mirror the push extension raises it from.
    private static func badge(_ unread: [ChatID: Int]) {
        var mirror = AppUnreadMirror()
        for (chat, count) in unread {
            mirror.set(AppPushThread.identifier(account: chat.account, chat: chat.jid), count)
        }
        try? mirror.save()
        #if os(macOS)
        NSApp.dockTile.badgeLabel = mirror.total > 0 ? "\(mirror.total)" : nil
        #else
        UNUserNotificationCenter.current().setBadgeCount(mirror.total, withCompletionHandler: nil)
        #endif
    }
}

#if os(iOS)
private struct PhoneTabs: View {
    let clients: ShellClients
    let chats: ChatListModel
    let callsLog: CallsLogModel
    let call: CallModel
    let contacts: ContactsModel
    @State private var addingAccount = false
    /// Settings has no list section of its own: nil.
    @State private var tab: ShellSection? = .chats
    /// What Settings (Saved messages) or a link asked of the Chats tab.
    @Binding var request: ShellRequest?

    var body: some View {
        // The previous version's order.
        TabView(selection: $tab) {
            Tab("Contacts", systemImage: "person.2", value: ShellSection.contacts) { columns(.contacts) }
                .accessibilityIdentifier("tab.contacts")
            Tab("Calls", systemImage: "phone", value: ShellSection.calls) { columns(.calls) }
                .accessibilityIdentifier("tab.calls")
            Tab("Chats", systemImage: "message", value: ShellSection.chats) { columns(.chats, request: chatsRequest) }
                .badge(chats.totalUnread)
                .accessibilityIdentifier("tab.chats")
            Tab("Settings", systemImage: "gear", value: ShellSection?.none) { SettingsView(settings: clients.settings, accounts: clients.accounts, security: clients.security, lock: clients.lock, onAddAccount: { addingAccount = true })
                .environment(\.openSavedMessages) { account in
                    request = .open(ChatID(account: account, jid: account))
                }
            }
                .accessibilityIdentifier("tab.settings")
        }
        .onChange(of: request) { if request != nil { tab = .chats } }
        .modifier(MinimizeTabBarOnScroll())
        .sheet(isPresented: $addingAccount) { AddAccountView(client: clients.onboarding) }
    }

    /// The Chats column takes a request as it comes, often before `onChange`
    /// here sees it: the tab turns as it is taken.
    private var chatsRequest: Binding<ShellRequest?> {
        Binding(get: { request }, set: { taken in
            if taken == nil, request != nil { tab = .chats }
            request = taken
        })
    }

    private func columns(_ section: ShellSection, request: Binding<ShellRequest?> = .constant(nil)) -> some View {
        Columns(section: section, clients: clients, chats: chats, callsLog: callsLog, call: call, contacts: contacts, request: request)
    }
}
#endif

/// A chat to open, and where in it: a search hit's message.
/// What one part of the app asks the chats' column to do.
enum ShellRequest: Equatable {
    case open(ChatID)
    case addContact(account: String, address: String, name: String)
    case join(ChatID, password: String?)
    case invitation(Invitation)
}

/// A pre-authorized `?roster;preauth=` link waiting for the user's word.
struct Invitation: Equatable {
    let account: String
    let inviter: String
    let uri: String
}

/// Who Add Contact adds, and to which account.
private struct ContactDraft: Identifiable {
    let account: String
    var address = ""
    var name = ""
    var id: String { "\(account)|\(address)" }
}

private struct OpenChat: Hashable {
    var id: ChatID
    var jump: Int64?
}

/// The list beside the chat (collapsing to one stack on a phone by itself),
/// the chat's info in an inspector. `section` nil: the list switches itself.
private struct Columns: View {
    let section: ShellSection?
    let clients: ShellClients
    let chats: ChatListModel
    let callsLog: CallsLogModel
    /// Whether a call is under way: no other is offered then.
    let call: CallModel
    let contacts: ContactsModel
    /// What another part of the app asked for: done, then let go.
    var request: Binding<ShellRequest?> = .constant(nil)
    @State private var joining: (room: ChatID, password: String?)?
    @State private var inviting: Invitation?
    @State private var picked: ShellSection = .chats
    /// The logged call whose chat the calls section shows.
    @State private var pickedCall: CallItem?
    /// The contact whose chat the contacts section shows.
    @State private var pickedContact: ChatID?
    /// Add Contact: the contacts section's, or a shared contact's card.
    @State private var addingContact: ContactDraft?
    @State private var selection: ChatID?
    @State private var jump: (chat: ChatID, key: Int64)?
    @State private var showsInfo = false
    /// The details' Search: the open chat's search comes up.
    @State private var searchRequests = 0
    @State private var showsSettings = false
    @State private var addingAccount = false
    @State private var composing = false
    @State private var answeringRequests = false
    /// What a sheet picked, done once the sheet is gone: a chat opened under
    /// a closing sheet leaves the app animating for good.
    @State private var afterSheet: (() -> Void)?
    @State private var viewing: MediaViewerModel?
    @State private var showsSecurity = false
    /// The room member whose card the details open with (a tap on a sender in the transcript).
    @State private var member: String?
    @FocusState private var searchFocused: Bool

    private var shown: ShellSection { section ?? picked }

    private func runAfterSheet() {
        afterSheet?()
        afterSheet = nil
    }

    /// The chat the detail column shows: the section's own pick.
    private var openChat: ChatID? {
        switch shown {
        case .chats: selection
        case .calls: pickedCall?.peer
        case .contacts: pickedContact
        }
    }

    var body: some View {
        NavigationSplitView {
            list
                .searchFocused($searchFocused)
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
                #if os(iOS)
                .modifier(BottomPicker(shows: section == nil) { sectionPicker })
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
                    if shown == .chats {
                        ToolbarItem(placement: .primaryAction) {
                            Button("New Chat", systemImage: "square.and.pencil") { composing = true }
                                #if os(iOS)
                                // The Mac's File menu has it (`ShellCommands`).
                                .keyboardShortcut("n", modifiers: .command)
                                #endif
                                .accessibilityIdentifier("chatlist.compose")
                        }
                    }
                }
                .sheet(isPresented: $showsSettings) {
                    SettingsView(
                        settings: clients.settings, accounts: clients.accounts, security: clients.security, lock: clients.lock,
                        onAddAccount: { addingAccount = true }, onClose: { showsSettings = false }
                    )
                    .environment(\.openSavedMessages) { account in
                        showsSettings = false
                        jump = nil
                        selection = ChatID(account: account, jid: account)
                    }
                    .sheet(isPresented: $addingAccount) { AddAccountView(client: clients.onboarding) }
                }
                .sheet(isPresented: $composing, onDismiss: runAfterSheet) {
                    NewChatView(model: NewChatModel(client: clients.compose)) { chat in
                        afterSheet = {
                            jump = nil
                            selection = chat
                        }
                    }
                    #if os(macOS)
                    .frame(minWidth: 420, minHeight: 520)
                    #endif
                }
                .sheet(item: $addingContact, onDismiss: runAfterSheet) { draft in
                    AddContactSheet(client: clients.compose, account: draft.account, address: draft.address, name: draft.name) { chat in
                        afterSheet = { pickedContact = chat }
                    }
                }
                .sheet(isPresented: $answeringRequests, onDismiss: runAfterSheet) {
                    NavigationStack {
                        ContactRequestsView(model: ContactRequestsModel(client: clients.compose)) { chat in
                            afterSheet = {
                                jump = nil
                                selection = chat
                            }
                            answeringRequests = false
                        }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                CloseButton(fallback: Text("Done")) { answeringRequests = false }
                            }
                        }
                    }
                    #if os(macOS)
                    .frame(minWidth: 420, minHeight: 420)
                    #endif
                }
        } detail: {
            if let chat = openChat {
                // A phone pushes the chat's details after it, so the chat's column has a stack of its own.
                if section != nil {
                    NavigationStack {
                        conversation(chat)
                            .navigationDestination(isPresented: $showsInfo) {
                                details(chat).navigationDestination(isPresented: $showsSecurity) { security(chat) }
                            }
                    }
                    .id(OpenChat(id: chat, jump: jump?.chat == chat ? jump?.key : nil))
                } else {
                    conversation(chat)
                        .inspector(isPresented: $showsInfo) {
                            details(chat).inspectorColumnWidth(min: 280, ideal: 340)
                                .sheet(isPresented: $showsSecurity) {
                                    NavigationStack {
                                        security(chat).toolbar {
                                            ToolbarItem(placement: .confirmationAction) {
                                                CloseButton(fallback: Text("Done")) { showsSecurity = false }
                                            }
                                        }
                                    }
                                    #if os(macOS)
                                    .frame(minWidth: 480, minHeight: 600)
                                    #endif
                                }
                        }
                        .id(OpenChat(id: chat, jump: jump?.chat == chat ? jump?.key : nil))
                }
            } else {
                switch shown {
                case .chats: placeholder("No chat selected", systemImage: "bubble.left.and.bubble.right")
                case .calls: placeholder("No call selected", systemImage: "phone")
                case .contacts: placeholder("No contact selected", systemImage: "person.2")
                }
            }
        }
        .onChange(of: request.wrappedValue, initial: true) { _, asked in
            guard let asked else { return }
            request.wrappedValue = nil
            switch asked {
            case .open(let chat):
                jump = nil
                selection = chat
            case .addContact(let account, let address, let name):
                addingContact = ContactDraft(account: account, address: address, name: name)
            case .join(let room, let password):
                joining = (room, password)
            case .invitation(let invitation):
                inviting = invitation
            }
        }
        .alert(
            Text("Add \(inviting?.inviter ?? "") to your contacts?"), isPresented: Binding(get: { inviting != nil }, set: { if !$0 { inviting = nil } }),
            presenting: inviting
        ) { invitation in
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                Task {
                    guard let jid = try? await clients.compose.acceptInvite(invitation.account, invitation.uri) else { return }
                    jump = nil
                    selection = ChatID(account: invitation.account, jid: jid)
                }
            }
        } message: { _ in
            Text("You will see each other's status, and they can message and call you.")
        }
        .confirmationDialog(
            Text("Join \(joining?.room.jid ?? "")?"), isPresented: Binding(get: { joining != nil }, set: { if !$0 { joining = nil } }), titleVisibility: .visible
        ) {
            Button("Join") {
                guard let (room, password) = joining else { return }
                Task {
                    let nick = await clients.compose.defaultNick(room.account)
                    try? await clients.compose.joinRoom(room.account, room.jid, nick, password)
                    jump = nil
                    selection = room
                }
            }
        }
        .focusedSceneValue(\.shellActions, section == nil ? ShellActions(
            newChat: {
                picked = .chats
                composing = true
            },
            show: { picked = $0 },
            find: {
                picked = .chats
                searchFocused = true
            }
        ) : nil)
    }

    private func conversation(_ chat: ChatID) -> some View {
        ConversationView(
            model: ConversationModel(chat: chat, client: clients.conversation, header: header(chat)),
            jumpTo: jump?.chat == chat ? jump?.key : nil,
            searchRequests: searchRequests,
            onInfo: {
                member = nil
                showsInfo.toggle()
            },
            onCall: { video in clients.call(chat, video) },
            recipientPicker: { onDone in
                AnyView(RecipientPicker(
                    title: Text("Forward"), action: Text("Send"), client: clients.compose, account: chat.account,
                    model: RecipientPickerModel(), onDone: onDone
                ))
            },
            onOpenMedia: { message, index in
                viewing = MediaViewerModel(chat: chat, client: clients.media, message: message, index: index)
            },
            onOpenMember: { nick in
                member = nick
                showsInfo = true
            },
            onMessagePrivately: { jid in
                showsInfo = false
                jump = nil
                selection = ChatID(account: chat.account, jid: jid)
            },
            onAddContact: { address, name in addingContact = ContactDraft(account: chat.account, address: address, name: name) },
            onKeys: {
                member = nil
                showsInfo = true
                showsSecurity = true
            }
        )
        .mediaViewer($viewing)
    }

    private func header(_ chat: ChatID) -> ChatHeader {
        let row = chats.chat(chat)
        return ChatHeader(title: row?.title ?? chats.title(of: chat), isRoom: row?.isRoom ?? false, isSelf: row?.isSelf ?? false, encrypted: row?.encrypted ?? false)
    }

    /// The chat's details; the invitation picker offers people, not rooms.
    private func details(_ chat: ChatID) -> some View {
        var people = clients.compose
        let all = clients.compose.recipients
        people.recipients = { account in try await all(account).filter { !$0.isRoom } }
        return ChatDetailsView(
            model: ChatDetailsModel(chat: chat, client: clients.details, header: header(chat)),
            onCall: { jid, video in clients.call(ChatID(account: chat.account, jid: jid), video) },
            // A phone's details cover the chat: back to it, with its search open.
            onSearch: {
                if section != nil { showsInfo = false }
                searchRequests += 1
            },
            onSecurity: { showsSecurity = true },
            invitePicker: { members, note, onDone in
                AnyView(RecipientPicker(
                    title: Text("Invite"), action: Text("Invite"), note: note, client: people, account: chat.account,
                    model: RecipientPickerModel(excluded: Set(members.map { ChatID(account: chat.account, jid: $0) })),
                    onDone: { chats in onDone(chats.map(\.jid)) }
                ))
            },
            media: AnyView(MediaStrip(chat: chat, client: clients.media)),
            onMessage: { jid in
                showsInfo = false
                jump = nil
                selection = ChatID(account: chat.account, jid: jid)
            },
            onGone: {
                showsInfo = false
                selection = nil
            },
            focus: member
        )
        // A new member's card is a new page: the details open it once.
        .id(member)
    }

    /// A chat's keys: pushed after its details on a phone, a sheet beside the inspector.
    private func security(_ chat: ChatID) -> some View {
        ChatSecurityView(model: ChatSecurityModel(chat: chat, client: clients.security))
    }

    /// The empty detail column, over the pattern. The whole column: on the
    /// Mac ContentUnavailableView hugs its label, the pattern with it.
    private func placeholder(_ title: LocalizedStringKey, systemImage: String) -> some View {
        ContentUnavailableView(title, systemImage: systemImage)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { WallpaperBackground(.pattern).ignoresSafeArea() }
    }

    private var sectionPicker: some View {
        Picker("Section", selection: $picked) {
            Label("Chats", systemImage: "message").tag(ShellSection.chats)
            Label("Calls", systemImage: "phone").tag(ShellSection.calls)
            Label("Contacts", systemImage: "person.2").tag(ShellSection.contacts)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder private var list: some View {
        switch shown {
        case .chats:
            ChatListView(
                model: chats, selection: $selection,
                onOpenMessage: { chat, key in
                    jump = (chat, key)
                    selection = chat
                },
                preview: { chat in
                    AnyView(ConversationPeek(
                        chat: chat.id, client: clients.conversation,
                        header: ChatHeader(title: chat.title, isRoom: chat.isRoom, isSelf: chat.isSelf)
                    ))
                },
                onCompose: { composing = true },
                onOpenRequests: { answeringRequests = true }
            )

        case .calls:
            CallsLogView(model: callsLog, selection: $pickedCall)

        case .contacts:
            ContactsView(
                model: contacts, selection: $pickedContact, canCall: !call.state.isLive,
                onCall: { clients.call($0, $1) },
                onInfo: { chat in
                    member = nil
                    pickedContact = chat
                    showsInfo = true
                },
                onAddContact: { addingContact = ContactDraft(account: $0) },
                onOpenRequests: { answeringRequests = true }
            )
        }
    }
}

#if os(iOS)
/// Chats | Calls at the foot of an iPad's list: a bar of its own on iOS 26
/// and later, the bar material before.
private struct BottomPicker<Bar: View>: ViewModifier {
    let shows: Bool
    @ViewBuilder let picker: () -> Bar

    func body(content: Content) -> some View {
        if !shows {
            content
        } else if #available(iOS 26, *) {
            content.safeAreaBar(edge: .bottom) {
                picker().padding(Space.medium).frame(maxWidth: .infinity)
            }
        } else {
            content.safeAreaInset(edge: .bottom) {
                picker().padding(Space.medium).frame(maxWidth: .infinity).background(.bar)
            }
        }
    }
}
#endif

#if os(macOS)
/// The Mac's menus over the focused window's shell: File ▸ New Chat in
/// place of New Window (⌘N), Chats ⌘1, Calls ⌘2 and Contacts ⌘3 in View, Find in Chat ⌘F
/// (the chat list's search while no chat is open) and Search Chats ⌥⌘F, the
/// open chat's Edit Last Message ⌘↑ and message field ⌘L, and the system's
/// sidebar, inspector and toolbar commands.
struct ShellCommands: Commands {
    @FocusedValue(\.shellActions) private var shell
    @FocusedValue(\.conversationCommands) private var conversation

    var body: some Commands {
        SidebarCommands()
        InspectorCommands()
        ToolbarCommands()
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { shell?.newChat() }
                .keyboardShortcut("n")
                .disabled(shell == nil)
        }
        CommandGroup(before: .sidebar) {
            Button("Chats") { shell?.show(.chats) }
                .keyboardShortcut("1")
                .disabled(shell == nil)
            Button("Calls") { shell?.show(.calls) }
                .keyboardShortcut("2")
                .disabled(shell == nil)
            Button("Contacts") { shell?.show(.contacts) }
                .keyboardShortcut("3")
                .disabled(shell == nil)
            Divider()
        }
        // Ahead of the system's Find submenu, which takes ⌘F first otherwise.
        CommandGroup(before: .textEditing) {
            Button("Find in Chat") { if let conversation { conversation.search() } else { shell?.find() } }
                .keyboardShortcut("f")
                .disabled(shell == nil && conversation == nil)
            Button("Search Chats") { shell?.find() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(shell == nil)
            Divider()
            Button("Edit Last Message") { conversation?.editLast() }
                .keyboardShortcut(.upArrow)
                .disabled(conversation == nil)
            Button("Go to Message Field") { conversation?.focusComposer() }
                .keyboardShortcut("l")
                .disabled(conversation == nil)
            Divider()
        }
    }
}
#endif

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

extension SettingsView {
    /// The settings with what the security feature adds -- an account's keys
    /// and certificates, the app's certificates -- and the lock's new PIN.
    init(
        settings: SettingsClient, accounts: AccountsClient, security: SecurityClient, lock: LockClient,
        onAddAccount: (() -> Void)? = nil, onClose: (() -> Void)? = nil
    ) {
        self.init(
            settings: settings, accounts: accounts, onAddAccount: onAddAccount, onClose: onClose,
            accountSecurity: { AnyView(AccountSecurityView(account: $0, client: security)) },
            appCertificates: AnyView(CertificatesSection(account: nil, client: security)),
            newPin: { done in AnyView(NewPinSheet(client: lock, done: done)) }
        )
    }
}

/// The lock screen making a PIN for the open store, in a sheet with a way out.
private struct NewPinSheet: View {
    let client: LockClient
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LockScreen(model: LockModel(mode: .change, client: client), onDone: done)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        CloseButton(fallback: Text("Cancel")) { dismiss() }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}
