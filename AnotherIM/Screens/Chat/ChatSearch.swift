import SwiftUI

/// Finding a message in the open chat, one hit at a time in the history
/// itself (anotherim-js `state/chat-search.ts`): hits come newest first,
/// a page at a time from the store; older walks down the list and reads
/// the next page past its end, newer walks back. Each step lands the
/// history on the hit (`show`). With `server` on, where the archive can
/// search, a first page asks it too: tacky stores what it finds and
/// answers from the store, which alone holds OMEMO bodies.
@MainActor
final class ChatSearchModel: ObservableObject {
    @Published private(set) var isOpen = false
    @Published var query = "" {
        didSet {
            if query != oldValue { typed() }
        }
    }
    @Published private(set) var hits: [TackyMessage] = []
    /// The hit the history shows; -1 before the first lands.
    @Published private(set) var index = -1
    @Published private(set) var isComplete = false
    @Published private(set) var isSearching = false
    /// A search has run for the query in the field.
    @Published private(set) var hasSearched = false
    @Published private(set) var hasFailed = false
    /// Searches also ask the archive; kept across closes.
    @Published private(set) var server = false
    /// The archive can search, so the server toggle is offered.
    @Published private(set) var remoteAvailable = false
    /// Moved by every open, so a field already up takes the keys again.
    @Published private(set) var focusRequest = 0
    /// The hit the history shows and where its words matched, for its bubble to mark.
    @Published private(set) var marked: ChatSearchMark?

    static let pageSize = 30
    static let typingPause = Duration.milliseconds(250)

    let owner: BareJID
    let chat: String
    /// Lands the history on the message stored at a stamp.
    var show: @MainActor (Int64) -> Void = { _ in }

    private let api: @MainActor () -> TackyAPI?
    private let tag: String
    private var cursor: Int64 = 0
    /// The query the hits answer, which paging repeats.
    private var matched = ""
    /// A step waits for the page that will hold its hit.
    private var pending = false
    private var typingTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    /// Moved by every open and close, so a late answer about the archive is dropped.
    private var capsGeneration: UInt64 = 0

    init(owner: BareJID, chat: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.chat = chat
        self.api = api
        tag = "\(chat)/search"
    }

    var hasOlder: Bool {
        hasSearched && (index + 1 < hits.count || !isComplete)
    }

    var hasNewer: Bool {
        index > 0
    }

    func open() {
        focusRequest &+= 1
        guard !isOpen else { return }
        isOpen = true
        askArchive()
    }

    func close() {
        guard isOpen else { return }
        capsGeneration &+= 1
        drop()
        isOpen = false
        remoteAvailable = false
        query = ""
        reset()
    }

    func toggleServer() {
        server.toggle()
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { run() }
    }

    /// Return in the field: a query nothing has answered yet is searched, else the next older hit.
    func submit() {
        if typingTask != nil || (!query.isEmpty && !hasSearched) {
            run()
        } else {
            older()
        }
    }

    func older() {
        if index + 1 < hits.count {
            land(index + 1)
        } else if !isComplete, !isSearching, cursor > 0 {
            pending = true
            issue(appending: true)
        }
    }

    func newer() {
        if index > 0 { land(index - 1) }
    }

    func run() {
        typingTask?.cancel()
        typingTask = nil
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        cancel()
        matched = text
        cursor = 0
        pending = true
        hits = []
        index = -1
        marked = nil
        hasSearched = true
        isComplete = false
        hasFailed = false
        issue(appending: false)
    }

    private func askArchive() {
        guard let api = api() else { return }
        capsGeneration &+= 1
        let asked = capsGeneration
        Task { [weak self, owner, chat] in
            let yes = (try? await api.mamFulltextSupported(owner.rawValue, chat: chat)) ?? false
            guard let self, asked == capsGeneration, isOpen else { return }
            remoteAvailable = yes
        }
    }

    private func typed() {
        typingTask?.cancel()
        typingTask = nil
        guard isOpen else { return }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drop()
            reset()
            return
        }
        typingTask = Task { [weak self] in
            try? await Task.sleep(for: ChatSearchModel.typingPause)
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    private func issue(appending: Bool) {
        guard let api = api() else { return }
        generation &+= 1
        let gen = generation
        isSearching = true
        let before = appending ? cursor : nil
        let source = !appending && server && remoteAvailable ? "both" : "local"
        searchTask = Task { [weak self, owner, chat, matched, tag] in
            do {
                let page = try await api.messageSearch(
                    owner.rawValue, chat: chat, query: matched, limit: ChatSearchModel.pageSize, tag: tag,
                    source: source, before: before
                )
                guard let self, gen == generation else { return }
                landed(page, appending: appending)
            } catch {
                guard let self, gen == generation else { return }
                failed(appending: appending)
            }
        }
    }

    private func landed(_ page: SearchPage, appending: Bool) {
        hits = appending ? hits + page.messages : page.messages
        cursor = page.last
        isSearching = false
        hasFailed = false
        isComplete = page.complete || page.last == 0
        if pending, hits.count > index + 1 {
            pending = false
            land(index + 1)
        }
    }

    private func failed(appending: Bool) {
        pending = false
        isSearching = false
        hasFailed = true
        isComplete = true
        if !appending { hits = [] }
    }

    private func land(_ newIndex: Int) {
        guard hits.indices.contains(newIndex) else { return }
        index = newIndex
        let hit = hits[newIndex]
        let ranges = (hit.content?.matches ?? []).map { $0.offset..<($0.offset + $0.length) }
        marked = ranges.isEmpty ? nil : ChatSearchMark(timestamp: hit.timestamp, ranges: ranges)
        show(hit.timestamp)
    }

    private func cancel() {
        generation &+= 1
        searchTask?.cancel()
        if isSearching, let api = api() {
            let owner = owner.rawValue
            let tag = tag
            Task { await api.messageCancel(owner, tag: tag) }
        }
        isSearching = false
    }

    private func drop() {
        typingTask?.cancel()
        typingTask = nil
        pending = false
        cancel()
    }

    private func reset() {
        hits = []
        index = -1
        marked = nil
        hasSearched = false
        isComplete = false
        hasFailed = false
    }
}

/// One message's matched words, in code points of what its bubble shows.
struct ChatSearchMark: Equatable, Sendable {
    let timestamp: Int64
    let ranges: [Range<Int>]
}

extension ChatSearchModel {
    /// The panel's words: which hit of how many, a "+" while pages are left;
    /// nil while there is nothing to say.
    var position: String? {
        if hasFailed {
            return String(localized: "Chat.search.failed", defaultValue: "Search failed")
        }
        guard hasSearched, !(isSearching && index < 0) else { return nil }
        guard !hits.isEmpty else {
            return String(localized: "Chat.search.none", defaultValue: "No results")
        }
        let total = isComplete ? "\(hits.count)" : "\(hits.count)+"
        return String(localized: "Chat.search.position", defaultValue: "\(max(index, 0) + 1) of \(total)")
    }
}

/// The field on the bar while the chat is searched, its Cancel beside it;
/// Return steps to the older hit, Shift+Return to the newer.
struct ChatSearchField: View {
    @ObservedObject var search: ChatSearchModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                TextField(String(localized: "Chat.search.placeholder", defaultValue: "Search this chat"), text: $search.query)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($isFocused)
                    .onSubmit(search.submit)
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        search.newer()
                        return .handled
                    }
                    .accessibilityIdentifier("chat.search.field")
                if !search.query.isEmpty {
                    Button {
                        search.query = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Search.clear", defaultValue: "Clear search"))
                }
            }
            .font(SharedStyle.Fonts.body)
            .padding(.horizontal, SharedStyle.Space.x8)
            .frame(height: SharedStyle.SearchBar.fieldHeight)
            .background(Material.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: SharedStyle.SearchBar.fieldHeight / 2, style: .continuous))

            Button(String(localized: .globalCancel), action: search.close)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.search.cancel")
        }
        .onAppear { isFocused = true }
        .onChange(of: search.focusRequest) { isFocused = true }
    }
}

/// In the composer's place, on its bar, while the chat is searched: which hit of how many.
struct ChatSearchPanel: View {
    @ObservedObject var search: ChatSearchModel

    var body: some View {
        HStack {
            if search.isSearching, search.index < 0 {
                ProgressView()
                    .controlSize(.small)
            } else if let position = search.position {
                Text(position)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .monospacedDigit()
                    .accessibilityIdentifier("chat.search.position")
            }
            Spacer(minLength: 0)
            if search.remoteAvailable {
                serverToggle
            }
        }
        .frame(minHeight: SharedStyle.Composer.searchHeight)
    }

    private var serverToggle: some View {
        let isOn = search.server
        return Button(action: search.toggleServer) {
            Text(String(localized: "Chat.search.server", defaultValue: "Server"))
                .font(SharedStyle.Fonts.subheadline.weight(.medium))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(SharedStyle.Label.chip)
                .background {
                    Capsule()
                        .fill(isOn ? AnyShapeStyle(SharedStyle.Colors.Elements.activeFill) : AnyShapeStyle(.fill.tertiary))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.18), value: isOn)
        .accessibilityHint(String(localized: "Chat.search.server.hint", defaultValue: "Also search the server's archive"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("chat.search.server")
    }
}

/// While the chat is searched, in the jump button's place: the older hit above, the newer below. It watches
/// the search itself, so a typed letter or a new hit redraws these two buttons, not the chat.
struct ChatSearchSteps: View {
    @ObservedObject var search: ChatSearchModel

    var body: some View {
        if search.hasSearched, !search.hits.isEmpty {
            VStack(spacing: SharedStyle.Space.x12) {
                Button(action: search.older) {
                    face("chevron.up")
                }
                .disabled(!search.hasOlder)
                .opacity(search.hasOlder ? 1 : 0.5)
                .accessibilityLabel(String(localized: "Chat.search.older", defaultValue: "Previous result"))
                .accessibilityIdentifier("chat.search.older")
                Button(action: search.newer) {
                    face("chevron.down")
                }
                .disabled(!search.hasNewer)
                .opacity(search.hasNewer ? 1 : 0.5)
                .accessibilityLabel(String(localized: "Chat.search.newer", defaultValue: "Next result"))
                .accessibilityIdentifier("chat.search.newer")
            }
        }
    }

    private func face(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .frame(width: 44, height: 44)
            .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
    }
}
