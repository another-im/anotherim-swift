import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ChatListCore
import SwiftUI

/// The chat list: invitations and a row for the contact requests on top (their
/// page is the shell's, `onOpenRequests`), a section per
/// account, the filter chips, search, swipes (read and pin on the left, mute
/// and close on the right) and the row's menu with the rest. A chosen chat is
/// `selection`; the shell opens it, and New Chat (`onCompose`). While the search holds words, the roster's other
/// contacts and the messages that match follow the chats; a message opens
/// its chat at it (`onOpenMessage`).
public struct ChatListView: View {
    @State private var editingTags = false
    @State private var model: ChatListModel
    @Binding var selection: ChatID?
    let onOpenMessage: (ChatID, Int64) -> Void
    /// The chat's newest messages, the row menu's preview (the shell's; nil: none).
    let preview: ((ChatSummary) -> AnyView)?
    /// Open New Chat (the shell's sheet); nil: the empty list offers nothing.
    let onCompose: (() -> Void)?
    /// Open the contact requests (the shell's page); nil: the list shows none.
    let onOpenRequests: (() -> Void)?
    @State private var confirming: Confirm?
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.standard

    private enum Confirm: Identifiable {
        case leave(ChatSummary), block(ChatSummary)
        var id: String {
            switch self {
            case .leave(let chat): "leave \(chat.id.account) \(chat.id.jid)"
            case .block(let chat): "block \(chat.id.account) \(chat.id.jid)"
            }
        }
    }

    public init(
        model: ChatListModel, selection: Binding<ChatID?>, onOpenMessage: @escaping (ChatID, Int64) -> Void = { _, _ in },
        preview: ((ChatSummary) -> AnyView)? = nil, onCompose: (() -> Void)? = nil, onOpenRequests: (() -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        _selection = selection
        self.onOpenMessage = onOpenMessage
        self.preview = preview
        self.onCompose = onCompose
        self.onOpenRequests = onOpenRequests
    }

    public var body: some View {
        @Bindable var model = model
        List(selection: $selection) {
            Group { rows }
            #if os(iOS)
                // Every row clear over the chats' wallpaper.
                .listRowBackground(Color.clear)
            #endif
        }
        #if os(macOS)
        // The Mac's sidebar has its search on top and its filter in its toolbar, as Mail and Notes.
        .searchable(text: $model.query, placement: .sidebar)
        .toolbar {
            ToolbarItem {
                filterPicker.pickerStyle(.menu)
            }
            ToolbarItem { tagsButton }
        }
        #else
        .listStyle(.plain)
        .searchable(text: $model.query)
        #endif
        .refreshable { await model.load() }
        .overlay { emptyState }
        #if os(iOS)
        // Over the chats' wallpaper, as a chat is (the Mac's sidebar keeps its own material).
        .scrollContentBackground(.hidden)
        .background { WallpaperBackground(wallpaper).ignoresSafeArea() }
        #endif
        .navigationTitle(Text("Chats", bundle: .module))
        .modifier(Subtitle(text: model.isSynchronizing ? Text("Synchronizing…", bundle: .module) : nil))
        .task { await model.watch() }
        .task { await model.watchRequests() }
        .task { await model.watchTags() }
        .sheet(isPresented: $editingTags) { TagsSheet(model: model) }
        .task(id: model.query) { await model.search() }
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { which in
            switch which {
            case .leave(let chat):
                Button(role: .destructive) { Task { await model.leave(chat) } } label: { Text("Leave and close", bundle: .module) }

            case .block(let chat):
                Button(role: .destructive) { Task { await model.setBlocked(chat, true) } } label: { Text("Block", bundle: .module) }
            }
        } message: { which in
            switch which {
            case .leave:
                Text("You leave the group and its chat leaves your list. Its history stays on this device; you can join again with Join Group in New Chat.", bundle: .module)

            case .block:
                Text("They will not be able to message or call you, and will not be told. You can unblock them any time.", bundle: .module)
            }
        }
    }
}

extension ChatListView {
    // MARK: Pieces

    /// The list's rows: the filter, invitations, requests, the chats by
    /// account, and the search's hits.
    @ViewBuilder private var rows: some View {
        #if os(iOS)
        if !model.isEmpty {
            Section {
                filterChips.listRowSeparator(.hidden)
            }
        }
        #endif
        if !model.invitations.isEmpty {
            Section {
                ForEach(model.invitations) { chat in
                    PeerRow(Text(verbatim: chat.title), subtitle: Text("Group invitation", bundle: .module), avatar: avatar(chat)) {
                        DecisionButtons(
                            accept: Text("Join", bundle: .module),
                            onAccept: { Task { await model.accept(chat) } },
                            onDecline: { Task { await model.decline(chat) } }
                        )
                    }
                }
            } header: {
                Text("Invitations", bundle: .module)
            }
        }
        if !model.requests.isEmpty, let onOpenRequests {
            // One row, as Signal's message requests: the people and the answers are on its page.
            Section {
                Button(action: onOpenRequests) {
                    HStack {
                        Label { Text("Contact Requests", bundle: .module).foregroundStyle(.primary) } icon: { Image(systemName: "person.crop.circle.badge.questionmark") }
                        Spacer(minLength: Space.small)
                        UnreadBadge(count: model.requests.count).accessibilityHidden(true)
                    }
                }
                .accessibilityValue(Text(verbatim: "\(model.requests.count)"))
                .accessibilityIdentifier("chatlist.requests")
            }
        }
        ForEach(model.sections) { section in
            Section {
                ForEach(section.chats) { chat in
                    ChatRow(chat: chat, line: model.line(for: chat), now: model.clock)
                        .tag(chat.id)
                        .accessibilityIdentifier("chatlist.chat.\(chat.id.jid)")
                        .swipeActions(edge: .leading) { leadingSwipes(chat) }
                        .swipeActions(edge: .trailing) { trailingSwipes(chat) }
                        .modifier(RowMenu(chat: chat, menu: { menu(chat) }, preview: preview))
                }
            } header: {
                if model.showsAccounts { Text(verbatim: section.account) }
            }
        }
        searchSections
    }

    #if os(iOS)

    private var filterChips: some View {
        @Bindable var model = model
        return HStack(spacing: Space.small) {
            FilterChips(selection: $model.filter, options: [
                .init(.all, Text("All", bundle: .module), id: "chatlist.filter.all"),
                .init(.unread, Text("Unread", bundle: .module), id: "chatlist.filter.unread"),
                .init(.groups, Text("Groups", bundle: .module), id: "chatlist.filter.groups")
            ] + model.tags.map { .init(.tag($0.id), Text(verbatim: $0.name), id: "chatlist.tag.\($0.id)") })
            tagsButton
        }
    }
    #else
    private var filterPicker: some View {
        @Bindable var model = model
        return Picker(selection: $model.filter) {
            Text("All", bundle: .module).tag(ChatListModel.Filter.all)
            Text("Unread", bundle: .module).tag(ChatListModel.Filter.unread)
            Text("Groups", bundle: .module).tag(ChatListModel.Filter.groups)
            ForEach(model.tags) { Text(verbatim: $0.name).tag(ChatListModel.Filter.tag($0.id)) }
        } label: {
            Label { Text("Show", bundle: .module) } icon: { Image(systemName: "line.3.horizontal.decrease.circle") }
        }
    }
    #endif

    /// The user's tags, Telegram's folders: made, renamed and removed here.
    private var tagsButton: some View {
        Button { editingTags = true } label: {
            Label { Text("Edit Tags", bundle: .module) } icon: { Image(systemName: "folder.badge.plus") }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(.secondary)
        .accessibilityIdentifier("chatlist.tags")
    }

    /// The search's other halves: contacts with no chat, then the messages, a page at a time.
    @ViewBuilder
    private var searchSections: some View {
        if !model.contactHits.isEmpty {
            Section {
                ForEach(model.contactHits) { hit in
                    PeerRow(
                        Text(verbatim: hit.name.isEmpty ? model.title(of: hit.id) : hit.name),
                        subtitle: addressLine(hit.id.jid, under: hit.name.isEmpty ? model.title(of: hit.id) : hit.name),
                        avatar: Avatar(name: hit.name.isEmpty ? hit.id.jid : hit.name, jid: hit.id.jid, account: hit.id.account)
                    )
                    .tag(hit.id)
                }
            } header: {
                Text("Contacts", bundle: .module)
            }
        }
        if !model.messageHits.isEmpty || model.isSearchingMessages || model.messageSearchFailed {
            Section {
                ForEach(model.messageHits) { hit in
                    Button { onOpenMessage(hit.chat, hit.key) } label: {
                        MessageHitRow(hit: hit, title: model.title(of: hit.chat), now: model.clock)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chatlist.hit")
                }
                if model.isSearchingMessages {
                    ProgressView().frame(maxWidth: .infinity)
                } else if model.hasMoreMessages {
                    Button { Task { await model.loadMoreMessages() } } label: { Text("More messages", bundle: .module) }
                        .frame(maxWidth: .infinity)
                        .onAppear { Task { await model.loadMoreMessages() } }
                } else if model.messageSearchFailed {
                    Text("The search did not finish.", bundle: .module).foregroundStyle(.secondary)
                }
            } header: {
                Text("Messages", bundle: .module)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.isLoaded, model.isEmpty, model.query.isEmpty, let why = model.loadError {
            ContentUnavailableView {
                Label { Text("Chats not loaded", bundle: .module) } icon: { Image(systemName: "exclamationmark.triangle") }
            } description: {
                Text(verbatim: why)
            } actions: {
                Button { Task { await model.load() } } label: { Text("Try Again", bundle: .module) }
                    .prominentButton()
                    .accessibilityIdentifier("chatlist.retry")
            }
        } else if model.isLoaded, model.isEmpty, model.query.isEmpty {
            ContentUnavailableView {
                Label { Text("No chats yet", bundle: .module) } icon: { Image(systemName: "bubble.left.and.bubble.right") }
            } description: {
                Text("Write to a contact, or start or join a group.", bundle: .module)
            } actions: {
                if let onCompose {
                    Button(action: onCompose) { Text("New Chat", bundle: .module) }
                        .prominentButton()
                        .accessibilityIdentifier("chatlist.empty.compose")
                }
            }
        } else if model.isLoaded, model.sections.isEmpty, model.invitations.isEmpty, model.requests.isEmpty, model.contactHits.isEmpty, model.messageHits.isEmpty, !model.isSearchingMessages {
            if model.query.isEmpty {
                ContentUnavailableView {
                    Label { Text("Nothing matches", bundle: .module) } icon: { Image(systemName: "line.3.horizontal.decrease") }
                } description: {
                    Text("No chat passes this filter.", bundle: .module)
                } actions: {
                    Button { model.filter = .all } label: { Text("Show All", bundle: .module) }
                        .accessibilityIdentifier("chatlist.showAll")
                }
            } else {
                ContentUnavailableView.search(text: model.query)
            }
        }
    }

    private var confirmTitle: Text {
        switch confirming {
        case .leave(let chat): Text("Leave and close \(chat.title)?", bundle: .module)
        case .block(let chat): Text("Block \(chat.title)?", bundle: .module)
        case nil: Text(verbatim: "")
        }
    }

    @ViewBuilder
    private func leadingSwipes(_ chat: ChatSummary) -> some View {
        if chat.unread > 0 {
            Button { Task { await model.markRead(chat) } } label: { Label { Text("Mark read", bundle: .module) } icon: { Image(systemName: "envelope.open") } }
                .accentTint()
        }
        Button { Task { await model.setPinned(chat, chat.pinned == 0) } } label: {
            chat.pinned == 0
                ? Label { Text("Pin", bundle: .module) } icon: { Image(systemName: "pin") }
                : Label { Text("Unpin", bundle: .module) } icon: { Image(systemName: "pin.slash") }
        }
        .tint(.warning)
    }

    @ViewBuilder
    private func trailingSwipes(_ chat: ChatSummary) -> some View {
        if !chat.isSelf {
            // A joined room asks first, so its row must not go before the answer.
            Button(role: asksBeforeClosing(chat) ? nil : .destructive) { close(chat) } label: { Label { Text("Close", bundle: .module) } icon: { Image(systemName: "xmark") } }
                .tint(.negative)
            Button {
                Task {
                    if chat.mute == nil { await model.mute(chat, for: .forever) } else { await model.setNotify(chat, chat.isRoom ? .mentions : .all) }
                }
            } label: {
                chat.mute == nil
                    ? Label { Text("Mute", bundle: .module) } icon: { Image(systemName: "bell.slash") }
                    : Label { Text("Unmute", bundle: .module) } icon: { Image(systemName: "bell") }
            }
            .tint(.secondary)
        }
    }

    @ViewBuilder
    private func menu(_ chat: ChatSummary) -> some View {
        if chat.unread > 0, chat.last != nil {
            Button { Task { await model.markRead(chat) } } label: { Label { Text("Mark read", bundle: .module) } icon: { Image(systemName: "envelope.open") } }
        }
        Button { Task { await model.setPinned(chat, chat.pinned == 0) } } label: {
            chat.pinned == 0
                ? Label { Text("Pin chat", bundle: .module) } icon: { Image(systemName: "pin") }
                : Label { Text("Unpin chat", bundle: .module) } icon: { Image(systemName: "pin.slash") }
        }
        if model.pinnedNeighbour(of: chat, -1) != nil {
            Button { Task { await model.movePinned(chat, -1) } } label: { Label { Text("Move Up", bundle: .module) } icon: { Image(systemName: "arrow.up") } }
        }
        if model.pinnedNeighbour(of: chat, 1) != nil {
            Button { Task { await model.movePinned(chat, 1) } } label: { Label { Text("Move Down", bundle: .module) } icon: { Image(systemName: "arrow.down") } }
        }
        if !chat.isSelf {
            MuteMenu(
                isMuted: chat.mute != nil,
                level: chat.isRoom ? (chat.notify ?? .mentions) : nil,
                onMute: { duration in Task { await model.mute(chat, for: duration) } },
                onNotify: { level in Task { await model.setNotify(chat, level) } }
            )
            if !chat.isRoom {
                if chat.blocked {
                    Button { Task { await model.setBlocked(chat, false) } } label: { Label { Text("Unblock", bundle: .module) } icon: { Image(systemName: "hand.raised.slash") } }
                } else {
                    Button(role: .destructive) { confirming = .block(chat) } label: { Label { Text("Block…", bundle: .module) } icon: { Image(systemName: "hand.raised") } }
                }
            }
            Divider()
            if chat.isRoom, chat.roomState == .joined || chat.roomState == .joining {
                Button(role: .destructive) { confirming = .leave(chat) } label: { Label { Text("Leave and close…", bundle: .module) } icon: { Image(systemName: "rectangle.portrait.and.arrow.right") } }
            } else {
                Button(role: .destructive) { close(chat) } label: { Label { Text("Close chat", bundle: .module) } icon: { Image(systemName: "xmark") } }
            }
        }
    }

    private func asksBeforeClosing(_ chat: ChatSummary) -> Bool {
        chat.isRoom && (chat.roomState == .joined || chat.roomState == .joining)
    }

    private func close(_ chat: ChatSummary) {
        if asksBeforeClosing(chat) {
            confirming = .leave(chat)
        } else {
            Task { await model.close(chat) }
        }
        if selection == chat.id { selection = nil }
    }

    private func avatar(_ chat: ChatSummary) -> Avatar {
        Avatar(name: chat.title, jid: chat.id.jid, account: chat.id.account, shape: chat.isRoom ? .room : .person, presence: chat.presence)
    }
}

/// The row's menu, with the chat's newest messages over it where the shell gives them.
private struct RowMenu<Menu: View>: ViewModifier {
    let chat: ChatSummary
    @ViewBuilder let menu: () -> Menu
    let preview: ((ChatSummary) -> AnyView)?

    func body(content: Content) -> some View {
        if let preview, !chat.invited {
            content.contextMenu { menu() } preview: { preview(chat) }
        } else {
            content.contextMenu { menu() }
        }
    }
}

/// The connection's state under the title, where the system has the place
/// for it; before iOS 26, a strip under the navigation bar.
private struct Subtitle: ViewModifier {
    let text: Text?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.navigationSubtitle(text ?? Text(verbatim: ""))
        #else
        if #available(iOS 26, *) {
            content.navigationSubtitle(text ?? Text(verbatim: ""))
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) {
                if let text {
                    HStack(spacing: Space.small) {
                        ProgressView().controlSize(.small)
                        text
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.tight)
                    .background(.bar)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        #endif
    }
}

/// A message the search found, as the row of its chat: the message in the
/// place of the last one, its time on the right.
struct MessageHitRow: View {
    let hit: MessageHit
    let title: String
    let now: Date
    @ScaledMetric(relativeTo: .body) private var avatarEdge = ChatRow.avatarSize

    var body: some View {
        HStack(spacing: Space.medium) {
            AvatarView(Avatar(name: title, jid: hit.chat.jid, account: hit.chat.account, shape: hit.isRoom ? .room : .person), size: avatarEdge)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.tight) {
                    Text(verbatim: title).font(.listTitle).lineLimit(1)
                    Spacer(minLength: Space.small)
                    Text(verbatim: TimeText().stamp(hit.date, now: now)).font(.listMeta).foregroundStyle(.secondary)
                }
                HStack(spacing: Space.tight) {
                    if let symbol = hit.preview.symbol { Image(systemName: symbol) }
                    Text(verbatim: [hit.preview.author.map { "\($0):" }, hit.preview.text].compactMap(\.self).joined(separator: " "))
                }
                .font(.listPreview)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
        }
        .padding(.vertical, Space.tight)
        .contentShape(.rect)
    }
}

/// A chat's row: its picture with presence, name, time; the second line
/// (typing, a draft, the last message with its ticks) and the marks (pinned,
/// muted, the unread badge with a mention).
struct ChatRow: View {
    #if os(macOS)
    static let avatarSize = AvatarSize.list
    #else
    static let avatarSize = AvatarSize.header
    #endif

    let chat: ChatSummary
    let line: ChatListModel.Line
    let now: Date
    @ScaledMetric(relativeTo: .body) private var avatarEdge = Self.avatarSize

    var body: some View {
        HStack(spacing: Space.medium) {
            AvatarView(Avatar(name: chat.title, jid: chat.id.jid, account: chat.id.account, shape: chat.isRoom ? .room : .person, presence: chat.isRoom ? nil : chat.presence), size: avatarEdge)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.tight) {
                    if chat.isRoom {
                        Image(systemName: "person.2.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Group", bundle: .module))
                    }
                    Text(verbatim: chat.isSelf ? String(localized: "Saved messages", bundle: .module) : chat.title)
                        .font(.listTitle)
                        .foregroundStyle(chat.roomState == .error ? AnyShapeStyle(.negative) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let address = chat.address {
                        Text(verbatim: address).font(.listMeta).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if chat.roomState == .error {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.negative)
                            .accessibilityLabel(Text("Could not join the group", bundle: .module))
                    }
                    if chat.blocked { Tag(Text("Blocked", bundle: .module), style: .tinted(.negative)) }
                    Spacer(minLength: Space.small)
                    if let date = chat.date {
                        // Unread and heard: the time in the accent, as the badge under it.
                        Text(verbatim: TimeText().stamp(date, now: now)).font(.listMeta)
                            .foregroundStyle(isLoud ? AnyShapeStyle(.accent) : AnyShapeStyle(.secondary))
                    }
                }
                HStack(alignment: .top, spacing: Space.tight) {
                    second.font(.listPreview).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: Space.small)
                    marks
                }
            }
        }
        .padding(.vertical, Space.tight)
        .accessibilityElement(children: .combine)
    }

    private var isLoud: Bool {
        (chat.unread > 0 || chat.unreadMentions > 0) && chat.mute == nil
    }

    @ViewBuilder
    private var second: some View {
        switch line {
        case .typing(let names):
            HStack(spacing: Space.tight) {
                TypingDots()
                typingText(names)
            }
            .foregroundStyle(.accent)

        case .draft(let text):
            Text("Draft:", bundle: .module).foregroundStyle(.negative) + Text(verbatim: " " + text)

        case .message(let preview):
            HStack(spacing: Space.tight) {
                if let delivery = chat.lastDelivery { DeliveryTicks(delivery) }
                if let symbol = preview.symbol { Image(systemName: symbol) }
                Text(verbatim: [preview.author.map { "\($0):" }, preview.text].compactMap(\.self).joined(separator: " "))
            }

        case .empty:
            Text("No messages yet", bundle: .module)
        }
    }

    private func typingText(_ names: [String]) -> Text {
        if names.allSatisfy(\.isEmpty) { return Text("typing", bundle: .module) }
        return switch names.count {
        case 1: Text("\(names[0]) is typing", bundle: .module)
        case 2: Text("\(names[0]) and \(names[1]) are typing", bundle: .module)
        default: Text("\(names.count) people are typing", bundle: .module)
        }
    }

    private var marks: some View {
        HStack(spacing: Space.tight) {
            if chat.pinned > 0 {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Pinned", bundle: .module))
            }
            if chat.mute != nil {
                Image(systemName: "bell.slash.fill").font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Muted", bundle: .module))
            }
            if chat.unread > 0 || chat.unreadMentions > 0 {
                UnreadBadge(count: chat.unread, mention: chat.unreadMentions > 0, muted: chat.mute != nil)
            }
        }
    }
}

#Preview("Chats") {
    NavigationStack {
        ChatListView(model: ChatListModel(client: .fixture()), selection: .constant(nil))
    }
}
