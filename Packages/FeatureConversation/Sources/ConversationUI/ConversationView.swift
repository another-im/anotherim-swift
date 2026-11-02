import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import ConversationCore
import SwiftUI
import UniformTypeIdentifiers

/// The chat: its header (picture, name, presence or who types; calls), the
/// banners (a pinned message, a stranger, no encryption, keys to review),
/// the transcript over the wallpaper, the composer on the glass, and the
/// selection's bar in its place while choosing. What leaves the feature is
/// a callback: the info, a call, the chats to forward to.
public struct ConversationView: View {
    @State private var model: ConversationModel
    let onInfo: () -> Void
    let onCall: (Bool) -> Void
    let recipientPicker: (@escaping ([ChatID]) -> Void) -> AnyView
    let onOpenMedia: ((MessageItem, Int) -> Void)?
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.plain
    @FocusState private var focused: Bool
    @State private var forwarding: [MessageItem]?
    @State private var info: MessageItem?
    @State private var reacting: MessageItem?
    @State private var searching = false
    @Environment(\.dismiss) private var dismiss

    /// `jumpTo`: land on this message (a search hit) rather than the newest.
    public init(
        model: ConversationModel,
        jumpTo: Int64? = nil,
        onInfo: @escaping () -> Void = {},
        onCall: @escaping (Bool) -> Void = { _ in },
        recipientPicker: @escaping (@escaping ([ChatID]) -> Void) -> AnyView = { _ in AnyView(EmptyView()) },
        onOpenMedia: ((MessageItem, Int) -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.jumpTo = jumpTo
        self.onInfo = onInfo
        self.onCall = onCall
        self.recipientPicker = recipientPicker
        self.onOpenMedia = onOpenMedia
    }

    private let jumpTo: Int64?

    public var body: some View {
        TranscriptView(onCall: onCall)
            .safeAreaInset(edge: .top, spacing: 0) { banners }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.selection != nil { selectionBar } else { ComposerView(focused: $focused) }
            }
            .background { WallpaperBackground(wallpaper).ignoresSafeArea() }
            .environment(model)
            .environment(\.messageActions, MessageActions(
                forward: { forwarding = [$0] },
                openMedia: onOpenMedia,
                info: { info = $0 },
                moreReactions: { reacting = $0 }
            ))
            .toolbar { toolbar }
            .navigationTitle(model.header.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            #else
            .toolbar(removing: .title)
            #endif
            .modifier(ChatSearch(model: model, searching: $searching, results: { searchResults }))
            .task(id: model.searchQuery) { await model.search() }
            .task {
                if let jumpTo {
                    Task { await model.window.jump(to: .key(jumpTo)) }
                }
                await model.run()
            }
            .onDisappear { model.close() }
            .dropDestination(for: URL.self) { urls, _ in
                model.composer.files += Self.outgoing(urls)
                return !urls.isEmpty
            }
            .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
            } message: {
                Text(verbatim: model.error ?? "")
            }
            .sheet(item: $info) { message in
                MessageInfoView(message: message).environment(model)
            }
            .sheet(item: $reacting) { message in
                EmojiPicker { emoji in Task { await model.react(emoji, to: message) } }
            }
            .sheet(isPresented: Binding(get: { forwarding != nil }, set: { if !$0 { forwarding = nil } })) {
                let messages = forwarding ?? []
                recipientPicker { targets in
                    Task {
                        for target in targets {
                            for message in messages { await model.forward(message, to: target) }
                        }
                    }
                    forwarding = nil
                    model.selection = nil
                }
            }
            .background { shortcuts }
    }

    // MARK: Header

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button(action: onInfo) {
                PeerHeader(Text(verbatim: model.header.isSelf ? String(localized: "Saved messages", bundle: .module) : model.header.title), subtitle: subtitle, avatar: avatar, size: .compact)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("conversation.header")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.selection == nil, model.header.callable, !model.header.isRoom, !model.header.isSelf {
                Button { onCall(false) } label: { Label { Text("Audio call", bundle: .module) } icon: { Image(systemName: "phone") } }
                    .accessibilityIdentifier("conversation.audio")
                Button { onCall(true) } label: { Label { Text("Video call", bundle: .module) } icon: { Image(systemName: "video") } }
                    .accessibilityIdentifier("conversation.video")
            }
            #if os(macOS)
            Button(action: onInfo) { Label { Text("Info", bundle: .module) } icon: { Image(systemName: "info.circle") } }
            #else
            if model.selection == nil, !searching {
                Button { searching = true } label: { Label { Text("Search in chat", bundle: .module) } icon: { Image(systemName: "magnifyingglass") } }
                    .accessibilityIdentifier("conversation.search")
            }
            #endif
        }
    }

    private var avatar: Avatar {
        let presence: Presence? = if case .presence(let presence) = model.header.status { presence } else { nil }
        return Avatar(name: model.header.title, jid: model.chat.jid, account: model.chat.account, shape: model.header.isRoom ? .room : .person, presence: presence)
    }

    private var subtitle: Text? {
        if !model.typing.isEmpty {
            let names = model.typing.filter { !$0.isEmpty }
            return names.isEmpty ? Text("typing…", bundle: .module) : Text("\(names.joined(separator: ", ")) typing…", bundle: .module)
        }
        switch model.header.status {
        case .presence(.online): return Text("online", bundle: .module)
        case .presence(.away): return Text("away", bundle: .module)
        case .presence(.busy): return Text("busy", bundle: .module)
        case .presence(.offline): return nil
        case .lastSeen(let date): return Text(verbatim: TimeText().lastSeen(date))
        case .members(let count): return Text("\(count) members", bundle: .module)
        case .none: return nil
        }
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        VStack(spacing: 0) {
            if let pin = model.header.pinned.first {
                Button { Task { await model.window.jump(to: .key(pin.key)) } } label: {
                    HStack(spacing: Space.small) {
                        Image(systemName: "pin.fill").foregroundStyle(.accent)
                        QuoteView(author: String(localized: "Pinned message", bundle: .module), tint: .accent, snippet: Snippet(pin.preview.text, symbol: pin.preview.symbol), filled: false)
                    }
                    .padding(.horizontal, Space.medium)
                    .padding(.vertical, Space.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conversation.pinned")
            }
            if model.header.stranger {
                Banner(Text("Add them to see when they are online, or block them.", bundle: .module), title: Text("Not in your contacts", bundle: .module), symbol: "person.crop.circle.badge.questionmark") {
                    HStack {
                        Button { Task { await model.addContact() } } label: { Text("Add", bundle: .module) }
                            .buttonStyle(.borderedProminent)
                        Button(role: .destructive) { Task { await model.block() } } label: { Text("Block", bundle: .module) }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(Space.small)
            } else if !model.header.isRoom, !model.header.isSelf, !model.header.encrypted, model.header.lock == nil {
                Banner(Text("Messages here can be read by the servers on the way.", bundle: .module), title: Text("Not encrypted", bundle: .module), symbol: "lock.open") {
                    Button { Task { await model.setEncrypted(true) } } label: { Text("Encrypt", bundle: .module) }
                        .buttonStyle(.bordered)
                }
                .padding(Space.small)
            }
            if model.header.keysToReview {
                Button(action: onInfo) {
                    Label { Text("New keys to review", bundle: .module) } icon: { Image(systemName: "key") }
                        .font(.footnote)
                        .padding(.horizontal, Space.medium)
                        .padding(.vertical, Space.tight)
                        .background(.caution.opacity(0.25), in: .capsule)
                        .padding(.top, Space.tight)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Selection

    private var selectionBar: some View {
        let chosen = model.selectedMessages
        return HStack {
            Button { model.selection = nil } label: { Text("Cancel", bundle: .module) }
            Spacer()
            Text("\(chosen.count) selected", bundle: .module).font(.headline)
            Spacer()
            Button { forwarding = chosen.filter(model.canForward) } label: { Image(systemName: "arrowshape.turn.up.right") }
                .disabled(!chosen.contains(where: model.canForward))
                .accessibilityLabel(Text("Forward", bundle: .module))
            Button(role: .destructive) { Task { await model.retractSelected() } } label: { Image(systemName: "trash") }
                .disabled(!chosen.contains(where: model.canRetract))
                .accessibilityLabel(Text("Delete for everyone", bundle: .module))
        }
        .padding(Space.medium)
        .anotherGlass(in: .rect(cornerRadius: 24))
        .padding(Space.small)
    }

    // MARK: Search

    @ViewBuilder
    private var searchResults: some View {
        ForEach(model.searchHits) { hit in
            Button {
                searching = false
                Task { await model.window.jump(to: .key(hit.key)) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: [hit.preview.author.map { "\($0):" }, hit.preview.text].compactMap(\.self).joined(separator: " ")).lineLimit(2)
                    Text(verbatim: TimeText().stamp(hit.date)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Keys (the Mac)

    private var shortcuts: some View {
        Group {
            Button("") {
                if let last = model.lastOwnEditable, model.composer.text.isEmpty { model.startEditing(last) }
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            Button("") { searching = true }
                .keyboardShortcut("f", modifiers: .command)
            Button("") { focused = true }
                .keyboardShortcut("l", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Search in the chat: always in the Mac's toolbar; on a phone only once
/// asked for (the glass in the toolbar), so the field does not sit over the chat.
private struct ChatSearch<Results: View>: ViewModifier {
    @Bindable var model: ConversationModel
    @Binding var searching: Bool
    @ViewBuilder let results: () -> Results

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .searchable(text: $model.searchQuery, isPresented: $searching, prompt: Text("Search in chat", bundle: .module))
            .searchSuggestions { results() }
        #else
        if searching {
            content
                .searchable(text: $model.searchQuery, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search in chat", bundle: .module))
                .searchSuggestions { results() }
        } else {
            content
        }
        #endif
    }
}

/// Files to send, copied out of whoever's sandbox they are in.
    static func outgoing(_ urls: [URL]) -> [OutgoingFile] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return nil }
            let type = UTType(filenameExtension: url.pathExtension) ?? .data
            let size = (try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return OutgoingFile(url: copy, name: url.lastPathComponent, mime: type.preferredMIMEType ?? "application/octet-stream", size: size)
        }
    }
}

/// A chat's newest messages, read-only: a chat list row's menu preview.
public struct ConversationPeek: View {
    @State private var model: ConversationModel
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.plain

    public init(chat: ChatID, client: ConversationClient, header: ChatHeader) {
        _model = State(initialValue: ConversationModel(chat: chat, client: client, header: header))
    }

    public var body: some View {
        TranscriptView(onCall: { _ in })
            .environment(model)
            .allowsHitTesting(false)
            .background { WallpaperBackground(wallpaper) }
            .frame(width: 340, height: 460)
            .task { await model.peek() }
    }
}

#Preview("Chat with Alice") {
    NavigationStack {
        ConversationView(model: ConversationModel(chat: ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), client: .fixture()))
    }
}

#Preview("Group") {
    NavigationStack {
        ConversationView(model: ConversationModel(
            chat: ChatID(account: Fixtures.account, jid: "hike@rooms.example.org"),
            client: .fixture(header: ChatHeader(title: "Hiking club", isRoom: true, status: .members(5), encrypted: true, members: Fixtures.occupants))
        ))
    }
}
