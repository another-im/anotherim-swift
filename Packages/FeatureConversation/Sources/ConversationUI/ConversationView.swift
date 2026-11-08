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
/// a callback: the info, a call, the chats to forward to, a room member's
/// card or a chat with them alone.
public struct ConversationView: View {
    @State private var model: ConversationModel
    let onInfo: () -> Void
    let onCall: (Bool) -> Void
    let recipientPicker: (@escaping ([ChatID]) -> Void) -> AnyView
    let onOpenMedia: ((MessageItem, Int) -> Void)?
    let onOpenMember: (String) -> Void
    let onMessagePrivately: (String) -> Void
    let onAddContact: (String, String) -> Void
    /// The chat's keys; nil: no lock in the header.
    let onKeys: (() -> Void)?
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.standard
    @FocusState private var focused: Bool
    @State private var forwarding: [MessageItem]?
    @State private var info: MessageItem?
    @State private var reacting: MessageItem?
    @State private var searching = false
    @State private var deletingSelection = false
    @State private var blockingStranger = false
    @State private var turningEncryptionOff = false
    @State private var showsScheduled = false

    /// `jumpTo`: land on this message (a search hit) rather than the newest.
    /// `onOpenMember`: a room member's card, by nick; `onMessagePrivately`: a
    /// chat with a room member alone, by their address.
    public init(
        model: ConversationModel,
        jumpTo: Int64? = nil,
        searchRequests: Int = 0,
        onInfo: @escaping () -> Void = {},
        onCall: @escaping (Bool) -> Void = { _ in },
        recipientPicker: @escaping (@escaping ([ChatID]) -> Void) -> AnyView = { _ in AnyView(EmptyView()) },
        onOpenMedia: ((MessageItem, Int) -> Void)? = nil,
        onOpenMember: @escaping (String) -> Void = { _ in },
        onMessagePrivately: @escaping (String) -> Void = { _ in },
        onAddContact: @escaping (_ address: String, _ name: String) -> Void = { _, _ in },
        onKeys: (() -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.jumpTo = jumpTo
        self.searchRequests = searchRequests
        self.onInfo = onInfo
        self.onCall = onCall
        self.recipientPicker = recipientPicker
        self.onOpenMedia = onOpenMedia
        self.onOpenMember = onOpenMember
        self.onMessagePrivately = onMessagePrivately
        self.onAddContact = onAddContact
        self.onKeys = onKeys
    }

    @State private var bottomBarHeight: CGFloat = 0
    private let jumpTo: Int64?
    /// Goes up when another screen asks for the chat's search (the details' Search).
    private let searchRequests: Int

    public var body: some View {
        TranscriptView(onCall: onCall)
            .onChange(of: searchRequests) { searching = true }
            .modifier(EdgeBar(edge: .top) { banners })
            .modifier(EdgeBar(edge: .bottom) {
                VStack(spacing: 0) {
                    if model.selection != nil { selectionBar } else { ComposerView(focused: $focused) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomBarHeight = $0 }
            })
            // Over the screen, just above the bar, not in it: coming and going
            // with the bar's height, it moved the transcript under the
            // reader's finger every frame (the scroll shaking near the
            // bottom). Nor over the transcript: the bar's scroll edge went.
            .overlay(alignment: .bottomTrailing) {
                JumpToNewestButton().padding(.bottom, bottomBarHeight)
            }
            .background { WallpaperBackground(wallpaper).ignoresSafeArea() }
            .environment(model)
            .environment(\.messageActions, MessageActions(
                forward: { forwarding = [$0] },
                openMedia: onOpenMedia,
                info: { info = $0 },
                moreReactions: { reacting = $0 },
                openMember: onOpenMember,
                messagePrivately: onMessagePrivately,
                addContact: onAddContact,
                mention: { nick in
                    model.mention(nick)
                    focused = true
                }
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
                if model.focusesOnOpen { focused = true }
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
            .alert(noticeTitle, isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
            } message: {
                noticeMessage
            }
            .focusedSceneValue(\.conversationCommands, ConversationCommands(
                editLast: { if let last = model.lastOwnEditable, model.composer.text.isEmpty { model.startEditing(last) } },
                search: { searching = true },
                focusComposer: { focused = true }
            ))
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
            #if os(iOS)
            .background { shortcuts }
            #endif
    }

    // MARK: Header

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) { headerButton }
        // The calls together; search (the Mac: the info) apart, a fixed gap between on 26.
        ToolbarItemGroup(placement: .primaryAction) {
            if model.selection == nil, model.canCall {
                #if os(iOS)
                // One button on a phone, video in its menu: with two, the lock
                // and search, the bar had no room left for the header.
                Menu {
                    videoCallButton
                } label: {
                    Label { Text("Audio call", bundle: .module) } icon: { Image(systemName: "phone") }
                } primaryAction: {
                    onCall(false)
                }
                .accessibilityIdentifier("conversation.audio")
                #else
                Button { onCall(false) } label: { Label { Text("Audio call", bundle: .module) } icon: { Image(systemName: "phone") } }
                    .accessibilityIdentifier("conversation.audio")
                videoCallButton
                #endif
            }
            if model.selection == nil, model.canGroupCall {
                Button { Task { await model.groupCall(video: false) } } label: {
                    Label { Text(model.header.roomCall == nil ? "Group call" : "Join call", bundle: .module) } icon: { Image(systemName: "phone") }
                }
                .accessibilityIdentifier("conversation.groupcall")
            }
        }
        if #available(iOS 26, macOS 26, *), model.selection == nil, model.canCall || model.canGroupCall {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        if let onKeys, model.selection == nil, model.header.lock == nil {
            ToolbarItem(placement: .primaryAction) { lockButton(onKeys) }
        }
        ToolbarItem(placement: .primaryAction) {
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

    private var videoCallButton: some View {
        Button { onCall(true) } label: { Label { Text("Video call", bundle: .module) } icon: { Image(systemName: "video") } }
            .accessibilityIdentifier("conversation.video")
    }

    /// The chat's lock: a tap opens its keys, the menu turns encryption on
    /// or off (off asks first). Amber while new keys wait for review.
    private func lockButton(_ onKeys: @escaping () -> Void) -> some View {
        let header = model.header
        let symbol = !header.encrypted ? "lock.open" : (header.keysToReview ? "lock.trianglebadge.exclamationmark" : "lock")
        return Menu {
            Picker(selection: Binding(get: { header.encrypted }, set: { on in
                if on { Task { await model.setEncrypted(true) } } else { turningEncryptionOff = true }
            })) {
                Text(verbatim: "OMEMO").tag(true)
                Text("No encryption", bundle: .module).tag(false)
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
            Button(action: onKeys) { Label { Text("Encryption keys", bundle: .module) } icon: { Image(systemName: "key") } }
        } label: {
            Label { Text(header.encrypted ? "Encrypted" : "Not encrypted", bundle: .module) } icon: {
                Image(systemName: symbol).foregroundStyle(header.encrypted && header.keysToReview ? AnyShapeStyle(.caution) : AnyShapeStyle(.primary))
            }
        } primaryAction: {
            onKeys()
        }
        .accessibilityIdentifier("conversation.lock")
        .confirmationDialog(Text("Turn encryption off?", bundle: .module), isPresented: $turningEncryptionOff, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.setEncrypted(false) } } label: { Text("Turn Off", bundle: .module) }
        } message: {
            Text("New messages in this chat go out unencrypted.", bundle: .module)
        }
    }

    private var headerButton: some View {
        Button(action: onInfo) {
            PeerHeader(Text(verbatim: model.header.isSelf ? String(localized: "Saved messages", bundle: .module) : model.header.title), subtitle: subtitle, avatar: avatar, size: .compact)
                // The bar sizes its title view by the ideal width; without it a name is cut short.
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("conversation.header")
    }

    private var avatar: Avatar {
        let presence: Presence? = if case .presence(let presence) = model.header.status { presence } else { nil }
        return Avatar(name: model.header.title, jid: model.chat.jid, account: model.chat.account, shape: model.header.isRoom ? .room : .person, presence: presence)
    }

    private var subtitle: Text? {
        // A name nobody vouched for stands with the address, before anything else.
        if let address = model.header.address { return Text(verbatim: address) }
        // A timer running stands before the rest.
        guard model.header.ephemeral > 0 else { return status }
        let length = Duration.seconds(model.header.ephemeral).formatted(.units(allowed: [.weeks, .days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
        let timer = Text(Image(systemName: "timer")) + Text(verbatim: " " + length)
        return status.map { timer + Text(verbatim: " · ") + $0 } ?? timer
    }

    private var status: Text? {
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
            if let call = model.header.roomCall, !call.joined, model.header.lock == nil {
                Banner(Text("\(call.count) in it", bundle: .module), title: Text("Call in progress", bundle: .module), symbol: "phone.fill") {
                    Button { Task { await model.groupCall(video: false) } } label: { Text("Join", bundle: .module) }
                        .prominentButton()
                        .accessibilityIdentifier("conversation.joincall")
                }
                .padding(Space.small)
            }
            if !model.header.subject.isEmpty {
                TopicBanner(subject: model.header.subject, onInfo: onInfo)
            }
            if !model.header.pinned.isEmpty {
                PinnedBanner(model: model)
            }
            if model.header.scheduled > 0 {
                Button { showsScheduled = true } label: {
                    Label { Text("\(model.header.scheduled) scheduled", bundle: .module) } icon: { Image(systemName: "calendar.badge.clock") }
                        .font(.footnote)
                        .padding(.horizontal, Space.medium)
                        .padding(.vertical, Space.tight)
                        .background(.fill.secondary, in: .capsule)
                        .padding(.top, Space.tight)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conversation.scheduled")
                .sheet(isPresented: $showsScheduled) { ScheduledList(model: model) }
            }
            if model.header.stranger {
                Banner(Text("Add them to see when they are online, or block them.", bundle: .module), title: Text("Not in your contacts", bundle: .module), symbol: "person.crop.circle.badge.questionmark") {
                    HStack {
                        Button { Task { await model.addContact() } } label: { Text("Add", bundle: .module) }
                            .prominentButton()
                        Button(role: .destructive) { blockingStranger = true } label: { Text("Block", bundle: .module) }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(Space.small)
                .confirmationDialog(Text("Block \(model.header.title)?", bundle: .module), isPresented: $blockingStranger, titleVisibility: .visible) {
                    Button(role: .destructive) { Task { await model.block() } } label: { Text("Block", bundle: .module) }
                    Button(role: .destructive) { Task { await model.reportSpam() } } label: { Text("Report Spam and Block", bundle: .module) }
                } message: {
                    Text("They cannot write to you or see your status.", bundle: .module)
                }
            } else if !model.header.isRoom, !model.header.isSelf, !model.header.encrypted, model.header.lock == nil {
                Banner(Text("Messages here can be read by the servers on the way.", bundle: .module), title: Text("Not encrypted", bundle: .module), symbol: "lock.open") {
                    Button { Task { await model.setEncrypted(true) } } label: { Text("Encrypt", bundle: .module) }
                        .buttonStyle(.bordered)
                }
                .padding(Space.small)
            } else if !model.header.isRoom, model.header.encrypted, model.header.noDevices, model.header.lock == nil {
                Banner(Text("They have no device that takes encrypted messages, so none can be sent.", bundle: .module), title: Text("No devices to encrypt to", bundle: .module), symbol: "lock.slash") {
                    Button(action: onInfo) { Text("Keys", bundle: .module) }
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
            Button(role: .destructive) { deletingSelection = true } label: { Image(systemName: "trash") }
                .disabled(!chosen.contains { model.canRetract($0) || model.canDeleteForMe($0) })
                .accessibilityLabel(Text("Delete", bundle: .module))
        }
        .confirmationDialog(Text("Delete messages?", bundle: .module), isPresented: $deletingSelection, titleVisibility: .visible) {
            let forEveryone = chosen.filter(model.canRetract).count
            let forMe = chosen.filter(model.canDeleteForMe).count
            if forEveryone > 0 {
                Button(role: .destructive) { Task { await model.retractSelected() } } label: {
                    Text("Delete \(forEveryone) for Everyone", bundle: .module)
                }
            }
            if forMe > 0 {
                Button(role: .destructive) { Task { await model.deleteSelectedForMe() } } label: {
                    Text("Delete \(forMe) for Me", bundle: .module)
                }
            }
        } message: {
            Text("For everyone: removed for everyone in the chat; clients that do not support it keep them. For me: removed from this device only.", bundle: .module)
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
}

extension ConversationView {
    // MARK: Room notices

    private var noticeTitle: Text {
        switch model.notice {
        case .declined(let who, _):
            let name = who.split(separator: "@").first.map(String.init) ?? who
            return Text("\(name) declined the invitation", bundle: .module)
        case .callFailed, nil:
            return Text("The call could not start", bundle: .module)
        }
    }

    private var noticeMessage: Text {
        switch model.notice {
        case .declined(_, let reason), .callFailed(let reason): Text(verbatim: reason)
        case nil: Text(verbatim: "")
        }
    }

    // MARK: Keys (the Mac)

    #if os(iOS)
    /// The keys on an iPad's keyboard; the Mac's menus offer `conversationCommands`.
    private var shortcuts: some View {
        Group {
            Button {
                if let last = model.lastOwnEditable, model.composer.text.isEmpty { model.startEditing(last) }
            } label: { Text("Edit Last Message", bundle: .module) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button { searching = true } label: { Text("Search in chat", bundle: .module) }
                .keyboardShortcut("f", modifiers: .command)
            Button { focused = true } label: { Text("Go to Message Field", bundle: .module) }
                .keyboardShortcut("l", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
    #endif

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

/// The open chat's keyboard actions, for an app's Commands menu
/// (`@FocusedValue(\.conversationCommands)`): edit the last message (⌘↑),
/// search (⌘F), the message field (⌘L).
public struct ConversationCommands {
    public let editLast: () -> Void
    public let search: () -> Void
    public let focusComposer: () -> Void
}

public extension FocusedValues {
    @Entry var conversationCommands: ConversationCommands?
}

/// A bar over the transcript's edge: the system's (with its scroll edge) on
/// 26 and later, an inset before.
private struct EdgeBar<Bar: View>: ViewModifier {
    let edge: VerticalEdge
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content.safeAreaBar(edge: edge, spacing: 0, content: bar)
        } else {
            content.safeAreaInset(edge: edge, spacing: 0, content: bar)
        }
    }
}

/// A bar's material before 26; on 26 the bar's scroll edge does it.
private struct BarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content
        } else {
            content.background(.bar)
        }
    }
}

/// A room's topic: one line, all of it a tap away; its menu opens the info.
private struct TopicBanner: View {
    let subject: String
    let onInfo: () -> Void
    @State private var expanded = false

    var body: some View {
        Button { expanded.toggle() } label: {
            Label {
                Text(verbatim: subject).lineLimit(expanded ? nil : 1).multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: "text.quote").foregroundStyle(.secondary)
            }
            .font(.footnote)
            .padding(.horizontal, Space.medium)
            .padding(.vertical, Space.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .modifier(BarBackground())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onInfo) { Label { Text("Info", bundle: .module) } icon: { Image(systemName: "info.circle") } }
        }
        .accessibilityLabel(Text("Topic: \(subject)", bundle: .module))
        .accessibilityHint(Text(expanded ? "Shows one line" : "Shows all of it", bundle: .module))
        .accessibilityIdentifier("conversation.topic")
    }
}

/// The chat's pins, newest first (as anotherim-js's pinned bar): a tap goes
/// to the one shown and moves on to the one pinned before it, the cross
/// unpins the one shown.
private struct PinnedBanner: View {
    let model: ConversationModel
    @State private var shown = 0

    var body: some View {
        // Read again before the parent drops it: the last pin gone leaves none.
        let pins = model.header.pinned
        if let pin = pins.isEmpty ? nil : pins[shown % pins.count] {
            bar(pin, index: shown % pins.count, of: pins.count)
        }
    }

    @ViewBuilder
    private func bar(_ pin: PinnedMessage, index: Int, of count: Int) -> some View {
        let title = count > 1
            ? String(localized: "Pinned message \(index + 1) of \(count)", bundle: .module)
            : String(localized: "Pinned message", bundle: .module)
        HStack(spacing: Space.small) {
            Button {
                shown = index + 1
                Task { await model.window.jump(to: .key(pin.key)) }
            } label: {
                HStack(spacing: Space.small) {
                    Image(systemName: pin.shared ? "pin.circle.fill" : "pin.fill").foregroundStyle(.accent)
                    QuoteView(author: title, tint: .accent, snippet: Snippet(pin.preview.text, symbol: pin.preview.symbol), filled: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("conversation.pinned")
            // Our own pin goes first; everyone's goes for everyone, by whoever may.
            if !pin.own, let sharedID = pin.sharedID {
                if model.mayPinForEveryone {
                    Button { Task { await model.setPinnedForEveryone(sharedID, false) } } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Unpin for Everyone", bundle: .module))
                    .accessibilityIdentifier("conversation.unpin")
                }
            } else {
                Button { Task { await model.setPinned(pin.key, false) } } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Unpin", bundle: .module))
                .accessibilityIdentifier("conversation.unpin")
            }
        }
        .padding(.horizontal, Space.medium)
        .padding(.vertical, Space.small)
        .modifier(BarBackground())
    }
}

/// Our messages waiting for their time: each goes now or not at all.
private struct ScheduledList: View {
    let model: ConversationModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.scheduledMessages) { message in
                VStack(alignment: .leading, spacing: Space.tight) {
                    Snippet(message.preview.text, symbol: message.preview.symbol).lineLimit(2)
                    Text(message.date, format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                        .font(.footnote).foregroundStyle(.secondary)
                    if let failed = message.failed {
                        Text(verbatim: failed.isEmpty ? String(localized: "Not sent", bundle: .module) : failed).font(.footnote).foregroundStyle(.negative)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { Task { await model.cancelScheduled(message) } } label: { Text("Cancel", bundle: .module) }
                    Button { Task { await model.sendScheduledNow(message) } } label: { Text("Send Now", bundle: .module) }
                }
                .contextMenu {
                    Button { Task { await model.sendScheduledNow(message) } } label: { Label { Text("Send Now", bundle: .module) } icon: { Image(systemName: "paperplane") } }
                    Button(role: .destructive) { Task { await model.cancelScheduled(message) } } label: { Label { Text("Cancel", bundle: .module) } icon: { Image(systemName: "trash") } }
                }
            }
            .navigationTitle(Text("Scheduled", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    CloseButton(fallback: Text("Done", bundle: .module)) { dismiss() }
                }
            }
            .task(id: model.header.scheduled) { await model.loadScheduled() }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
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

/// A chat's newest messages, read-only: a chat list row's menu preview.
public struct ConversationPeek: View {
    @State private var model: ConversationModel
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.standard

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

#Preview("Group, out of it") {
    var header = ChatHeader(title: "Hiking club", isRoom: true, lock: .notJoined, members: Fixtures.occupants)
    header.roomExit = .kicked(by: "Alice", reason: "Spam")
    return NavigationStack {
        ConversationView(model: ConversationModel(chat: ChatID(account: Fixtures.account, jid: "hike@rooms.example.org"), client: .fixture(header: header)))
    }
}

#Preview("Group") {
    var header = ChatHeader(title: "Hiking club", isRoom: true, status: .members(5), encrypted: true, members: Fixtures.occupants)
    header.subject = "Saturday: the ridge trail, 8:00 at the station"
    header.roomCall = RoomCall(room: "call-1@rooms.example.org", count: 3, joined: false)
    return NavigationStack {
        ConversationView(model: ConversationModel(chat: ChatID(account: Fixtures.account, jid: "hike@rooms.example.org"), client: .fixture(header: header)))
    }
}
